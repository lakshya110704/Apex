import AuthenticationServices
import CryptoKit
import UIKit

/// Browser sign-in for the Apex GitHub App (authorization code with PKCE).
/// The client ID and secret come from private/GitHub.json, which is copied into the app and never committed.
enum GitHubAuth {
    struct Config: Codable, Equatable {
        var clientID: String
        var clientSecret: String

        static func load(bundle: Bundle = .main) -> Config? {
            guard let url = bundle.url(forResource: "GitHub", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let config = try? JSONDecoder().decode(Config.self, from: data),
                  !config.clientID.isEmpty, !config.clientSecret.isEmpty else { return nil }
            return config
        }
    }

    struct Token: Codable, Equatable {
        var access: String
        var refresh: String?
        var expiresAt: Date?

        func isExpired(now: Date = Date()) -> Bool {
            guard let expiresAt else { return false }
            return now >= expiresAt.addingTimeInterval(-60)
        }
    }

    enum AuthError: Error, Equatable {
        case cancelled, badCallback, offline, rejected

        var message: String {
            switch self {
            case .cancelled:   return "Sign-in was cancelled."
            case .badCallback: return "GitHub's answer didn't match this sign-in. Try again."
            case .offline:     return "Couldn't reach GitHub. Check your connection."
            case .rejected:    return "GitHub didn't accept the sign-in. Try again."
            }
        }
    }

    static let callbackScheme = "apex"
    static let redirectURI = "apex://github-callback"
    private static let account = "github.token"

    // MARK: - Stored token

    static var storedToken: Token? {
        KeychainStore.get(account).flatMap { try? JSONDecoder().decode(Token.self, from: Data($0.utf8)) }
    }

    @discardableResult
    static func store(_ token: Token?) -> Bool {
        let text = token.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }
        return KeychainStore.set(text ?? "", for: account)
    }

    // MARK: - Building and reading requests (pure, tested)

    static func randomString(bytes: Int = 32) -> String {
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<bytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func authorizeURL(clientID: String, state: String, challenge: String) -> URL {
        var parts = URLComponents(string: "https://github.com/login/oauth/authorize")!
        parts.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "state", value: state),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        return parts.url!
    }

    /// The code in the callback, only if it answers the sign-in we started.
    static func code(from callback: URL, state: String) -> Result<String, AuthError> {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { return .failure(.badCallback) }
        if value("error") == "access_denied" { return .failure(.cancelled) }
        guard let code = value("code"), !code.isEmpty else { return .failure(.badCallback) }
        return .success(code)
    }

    /// GitHub answers 200 for refusals too, with an "error" field instead of a token.
    static func token(from body: Data, now: Date = Date()) -> Token? {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let access = json["access_token"] as? String, !access.isEmpty else { return nil }
        let lifetime = json["expires_in"] as? Double
        return Token(access: access,
                     refresh: json["refresh_token"] as? String,
                     expiresAt: lifetime.map { now.addingTimeInterval($0) })
    }

    // MARK: - Network

    static func requestToken(_ parameters: [String: String]) async -> Result<Token, AuthError> {
        var request = URLRequest(url: URL(string: "https://github.com/login/oauth/access_token")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(parameters)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, status < 500 else { return .failure(.offline) }
        guard let token = token(from: data) else { return .failure(.rejected) }
        return .success(token)
    }

    /// Opens GitHub's sign-in page and swaps the answer for a token.
    @MainActor
    static func signIn(_ config: Config) async -> Result<Token, AuthError> {
        let state = randomString()
        let verifier = randomString()
        let url = authorizeURL(clientID: config.clientID, state: state, challenge: challenge(for: verifier))
        let anchor = PresentationAnchor()

        let callback: URL? = await withCheckedContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callback, _ in
                continuation.resume(returning: callback)
            }
            session.presentationContextProvider = anchor
            if !session.start() { continuation.resume(returning: nil) }
        }
        withExtendedLifetime(anchor) {}
        guard let callback else { return .failure(.cancelled) }

        switch code(from: callback, state: state) {
        case .failure(let error):
            return .failure(error)
        case .success(let code):
            return await requestToken([
                "client_id": config.clientID,
                "client_secret": config.clientSecret,
                "code": code,
                "redirect_uri": redirectURI,
                "code_verifier": verifier,
            ])
        }
    }

    private final class PresentationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first ?? ASPresentationAnchor()
        }
    }
}
