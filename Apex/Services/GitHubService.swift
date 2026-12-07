import Foundation
import Observation

@Observable
final class GitHubService {
    var todayCommits: Int = 0
    var activeRepos: [String] = []
    var isLoading = false
    /// Why the last fetch failed, in words for Settings. Nil after a fetch that worked.
    var lastError: String?
    var lastFetched: Date?

    func fetchActivity(username: String) async {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }

        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.github.com/users/\(encoded)/events/public?per_page=100") else {
            fail(Self.FetchError.badUsername)
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ApexApp/1.0", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            fail(.offline)
            return
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch Self.activity(status: status, body: data) {
        case .success(let activity):
            todayCommits = activity.commits
            activeRepos = activity.repos
            lastError = nil
            lastFetched = Date()
        case .failure(let error):
            fail(error)
        }
    }

    /// Keeps the last good numbers out of the coach when they could be stale.
    private func fail(_ error: FetchError) {
        todayCommits = 0
        activeRepos = []
        lastError = error.message
    }

    // MARK: - Parsing (pure, tested)

    enum FetchError: Error, Equatable {
        case badUsername, notFound, rateLimited, offline, unexpected(Int)

        var message: String {
            switch self {
            case .badUsername:    return "That doesn't look like a GitHub username."
            case .notFound:       return "GitHub has no user with that name."
            case .rateLimited:    return "GitHub's hourly limit was reached. Apex will try again later."
            case .offline:        return "Couldn't reach GitHub. Check your connection."
            case .unexpected(let code): return "GitHub answered with an error (\(code))."
            }
        }
    }

    struct Activity: Equatable {
        var commits: Int
        var repos: [String]
    }

    /// Today's pushes from a public events response. GitHub stopped listing commits in public push events,
    /// so a push without a commit list or size counts as one commit.
    static func activity(status: Int, body: Data, now: Date = Date(), calendar: Calendar = .current) -> Result<Activity, FetchError> {
        switch status {
        case 200: break
        case 404: return .failure(.notFound)
        case 403, 429: return .failure(.rateLimited)
        default: return .failure(.unexpected(status))
        }
        guard let events = try? JSONSerialization.jsonObject(with: body) as? [[String: Any]] else {
            return .failure(.unexpected(status))
        }

        let todayStart = calendar.startOfDay(for: now)
        let formatter = ISO8601DateFormatter()
        var commits = 0
        var repos: [String] = []

        for event in events {
            guard event["type"] as? String == "PushEvent",
                  let createdAt = event["created_at"] as? String,
                  let date = formatter.date(from: createdAt),
                  date >= todayStart,
                  let repoName = (event["repo"] as? [String: Any])?["name"] as? String
            else { continue }

            let payload = event["payload"] as? [String: Any]
            let listed = (payload?["commits"] as? [[String: Any]])?.count
            let size = payload?["size"] as? Int
            commits += max(listed ?? size ?? 1, 1)
            let short = repoName.components(separatedBy: "/").last ?? repoName
            if !repos.contains(short) { repos.append(short) }
        }
        return .success(Activity(commits: commits, repos: repos))
    }
}
