import Foundation
import Observation

@Observable
final class GitHubService {
    var todayCommits: Int = 0
    var activeRepos: [String] = []
    var isLoading = false
    /// Why the last sign-in or fetch failed, in words for Settings. Nil after one that worked.
    var lastError: String?
    var lastFetched: Date?
    /// The signed-in account, once GitHub has told us its name.
    var login: String?
    var isSignedIn = GitHubAuth.storedToken != nil
    /// Nil when this build has no private/GitHub.json.
    let config = GitHubAuth.Config.load()

    @MainActor
    func signIn() async {
        guard let config else { return }
        lastError = nil
        switch await GitHubAuth.signIn(config) {
        case .success(let token):
            guard GitHubAuth.store(token) else {
                lastError = "Couldn't save the sign-in on this phone."
                return
            }
            isSignedIn = true
            await refresh()
        case .failure(.cancelled):
            break
        case .failure(let error):
            lastError = error.message
        }
    }

    @MainActor
    func signOut() {
        GitHubAuth.store(nil)
        isSignedIn = false
        login = nil
        todayCommits = 0
        activeRepos = []
        lastError = nil
        lastFetched = nil
    }

    /// Counts the signed-in account's commits today. Does nothing when signed out.
    @MainActor
    func refresh() async {
        guard !isLoading, isSignedIn else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let token = try await validToken()
            let user = try Self.decode(User.self, try await get("/user", token: token))
            let activity = try await todaysActivity(login: user.login, token: token)
            guard isSignedIn else { return }
            login = user.login
            todayCommits = activity.commits
            activeRepos = activity.repos
            lastError = nil
            lastFetched = Date()
        } catch let error as FetchError {
            if error == .signedOut { signOut() }
            fail(error)
        } catch {
            fail(.offline)
        }
    }

    /// Keeps the last good numbers out of the coach when they could be stale.
    private func fail(_ error: FetchError) {
        todayCommits = 0
        activeRepos = []
        lastError = error.message
    }

    // MARK: - Requests

    @MainActor
    private func validToken() async throws -> String {
        guard let token = GitHubAuth.storedToken else { throw FetchError.signedOut }
        guard token.isExpired() else { return token.access }
        guard let config, let refresh = token.refresh else { throw FetchError.signedOut }
        switch await GitHubAuth.requestToken([
            "client_id": config.clientID,
            "client_secret": config.clientSecret,
            "grant_type": "refresh_token",
            "refresh_token": refresh,
        ]) {
        case .success(let new):
            GitHubAuth.store(new)
            return new.access
        case .failure(.offline):
            throw FetchError.offline
        case .failure:
            throw FetchError.signedOut
        }
    }

    private func get(_ path: String, query: [String: String] = [:], token: String) async throws -> Data {
        var parts = URLComponents(string: "https://api.github.com")!
        parts.path = path
        parts.queryItems = query.isEmpty ? nil : query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw FetchError.unexpected(0) }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ApexApp/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        if let error = Self.error(status: http?.statusCode ?? 0,
                                  remaining: http?.value(forHTTPHeaderField: "x-ratelimit-remaining")) {
            throw error
        }
        return data
    }

    /// Every page of a list, up to 500 items.
    private func pages<Item>(_ path: String, query: [String: String] = [:], token: String,
                             read: (Data) throws -> [Item]) async throws -> [Item] {
        var all: [Item] = []
        for page in 1...5 {
            let query = query.merging(["per_page": "100", "page": "\(page)"]) { _, new in new }
            let items = try read(try await get(path, query: query, token: token))
            all += items
            if items.count < 100 { break }
        }
        return all
    }

    /// Commits by this account since midnight, on any branch of the repositories the app was installed on.
    private func todaysActivity(login: String, token: String) async throws -> Activity {
        let start = Calendar.current.startOfDay(for: Date())
        let since = ISO8601DateFormatter().string(from: start)

        var repos: [Repo] = []
        let installations = try Self.decode(Installations.self, try await get("/user/installations", token: token))
        for installation in installations.installations {
            repos += try await pages("/user/installations/\(installation.id)/repositories", token: token) {
                try Self.decode(Repositories.self, $0).repositories
            }
        }

        var commits: [(repo: String, sha: String)] = []
        for repo in Self.pushed(repos, since: start) {
            let branches = try await pages("/repos/\(repo.full_name)/branches", token: token) {
                try Self.decode([Branch].self, $0)
            }
            for branch in branches {
                let found = try await pages("/repos/\(repo.full_name)/commits",
                                            query: ["sha": branch.name, "author": login, "since": since],
                                            token: token) { try Self.decode([Commit].self, $0) }
                commits += found.map { (repo.name, $0.sha) }
            }
        }
        return Self.activity(commits)
    }

    // MARK: - Reading answers (pure, tested)

    enum FetchError: Error, Equatable {
        case signedOut, rateLimited, offline, unexpected(Int)

        var message: String {
            switch self {
            case .signedOut:    return "GitHub signed Apex out. Sign in again."
            case .rateLimited:  return "GitHub's hourly limit was reached. Apex will try again later."
            case .offline:      return "Couldn't reach GitHub. Check your connection."
            case .unexpected(let code): return "GitHub answered with an error (\(code))."
            }
        }
    }

    struct Activity: Equatable {
        var commits: Int
        var repos: [String]
    }

    struct User: Decodable { let login: String }
    struct Installations: Decodable {
        struct Installation: Decodable { let id: Int }
        let installations: [Installation]
    }
    struct Repo: Decodable {
        let name: String
        let full_name: String
        let pushed_at: String?
    }
    struct Repositories: Decodable { let repositories: [Repo] }
    struct Branch: Decodable { let name: String }
    struct Commit: Decodable { let sha: String }

    static func error(status: Int, remaining: String?) -> FetchError? {
        switch status {
        case 200: return nil
        case 401: return .signedOut
        case 429: return .rateLimited
        case 403 where remaining == "0": return .rateLimited
        default: return .unexpected(status)
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw FetchError.unexpected(200) }
        return value
    }

    /// Only repositories pushed to since the day began can hold today's commits.
    static func pushed(_ repos: [Repo], since start: Date) -> [Repo] {
        let formatter = ISO8601DateFormatter()
        return repos.filter { repo in
            guard let date = repo.pushed_at.flatMap(formatter.date(from:)) else { return false }
            return date >= start
        }
    }

    /// A commit on several branches counts once.
    static func activity(_ commits: [(repo: String, sha: String)]) -> Activity {
        var seen: Set<String> = []
        var repos: [String] = []
        for commit in commits where seen.insert(commit.sha).inserted {
            if !repos.contains(commit.repo) { repos.append(commit.repo) }
        }
        return Activity(commits: seen.count, repos: repos)
    }
}
