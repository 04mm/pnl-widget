import Foundation
import CryptoKit

/// OAuth 2.1 (PKCE, public client, dynamic client registration) for Arbitrack's MCP server.
/// Endpoints come from https://arbitrack.com/.well-known/oauth-authorization-server/api/auth
public enum ArbitrackOAuth {
    public static let mcpURL = "https://arbitrack.com/api/mcp"
    static let authorizeURL = "https://arbitrack.com/api/auth/oauth2/authorize"
    static let tokenURL = "https://arbitrack.com/api/auth/oauth2/token"
    static let registerURL = "https://arbitrack.com/api/auth/oauth2/register"
    public static let callbackScheme = "pnlwidget"
    public static let redirectURI = "pnlwidget://oauth/callback"
    static let scope = "openid offline_access mcp:read"

    public enum OAuthError: LocalizedError {
        case server(String)
        case notSignedIn
        case badCallback(String)
        public var errorDescription: String? {
            switch self {
            case .server(let s): return "Arbitrack sign-in error: \(s.prefix(300))"
            case .notSignedIn: return "Not signed in to Arbitrack. Open the app and tap Sign in."
            case .badCallback(let s): return "Sign-in was not completed: \(s)"
            }
        }
    }

    // MARK: Stored state (App Group, so the widget can refresh tokens too)

    public struct Tokens: Codable {
        public var clientId: String
        public var accessToken: String?
        public var refreshToken: String?
        public var expiresAt: Date?
    }

    private static let key = "oauth.v1"

    public static func load() -> Tokens? {
        guard let d = SharedStore.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Tokens.self, from: d)
    }

    static func save(_ t: Tokens) {
        if let d = try? JSONEncoder().encode(t) { SharedStore.set(d, forKey: key) }
    }

    public static var isSignedIn: Bool { load()?.refreshToken != nil || load()?.accessToken != nil }

    public static func signOut() {
        guard var t = load() else { return }
        t.accessToken = nil; t.refreshToken = nil; t.expiresAt = nil
        save(t)
    }

    // MARK: Step 1: register the app as a public client (once)

    static func clientId() async throws -> String {
        if let id = load()?.clientId { return id }
        let body: [String: Any] = [
            "client_name": "PNL Widget (iOS)",
            "redirect_uris": [redirectURI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
            "scope": scope,
        ]
        var req = URLRequest(url: URL(string: registerURL)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await send(req)
        guard let id = json["client_id"] as? String else { throw OAuthError.server("no client_id in registration response") }
        save(Tokens(clientId: id))
        return id
    }

    // MARK: Step 2: build the authorize URL (the app opens it in ASWebAuthenticationSession)

    public struct PendingAuth {
        public let url: URL
        let verifier: String
        let state: String
        let clientId: String
    }

    public static func beginSignIn() async throws -> PendingAuth {
        DebugLog.log("auth: sign-in started (saved client: \(load()?.clientId != nil))")
        let id = try await clientId()
        let verifier = randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = randomString(24)
        var c = URLComponents(string: authorizeURL)!
        c.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: id),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "scope", value: scope),
            .init(name: "state", value: state),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "resource", value: mcpURL),
            .init(name: "prompt", value: "consent"),
        ]
        return PendingAuth(url: c.url!, verifier: verifier, state: state, clientId: id)
    }

    // MARK: Step 3: exchange the code from the callback for tokens

    public static func finishSignIn(_ pending: PendingAuth, callback: URL) async throws {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ n: String) -> String? { items.first { $0.name == n }?.value }
        DebugLog.log("auth: browser returned \(callback.absoluteString)")
        if let err = q("error") { throw OAuthError.badCallback(q("error_description") ?? err) }
        guard q("state") == pending.state, let code = q("code") else {
            throw OAuthError.badCallback("missing code or state mismatch")
        }
        try await tokenRequest([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": pending.clientId,
            "code_verifier": pending.verifier,
            "resource": mcpURL,
        ], clientId: pending.clientId)
    }

    // MARK: Access token for API calls (refreshes when needed)

    public static func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        try await RefreshGate.shared.run { try await _validAccessToken(forceRefresh: forceRefresh) }
    }

    /// Serializes refreshes within one process (doc: "serialize refreshes").
    actor RefreshGate {
        static let shared = RefreshGate()
        private var running: Task<String, Error>?
        func run(_ op: @escaping @Sendable () async throws -> String) async throws -> String {
            if let running { return try await running.value }
            let task = Task { try await op() }
            running = task
            defer { running = nil }
            return try await task.value
        }
    }

    private static func _validAccessToken(forceRefresh: Bool) async throws -> String {
        guard let t = load() else { throw OAuthError.notSignedIn }
        if !forceRefresh, let at = t.accessToken, (t.expiresAt ?? .distantFuture) > Date().addingTimeInterval(60) {
            return at
        }
        guard let rt = t.refreshToken else {
            if let at = t.accessToken, !forceRefresh { return at }
            DebugLog.log("auth: no refresh token saved, need to sign in again")
            throw OAuthError.notSignedIn
        }
        DebugLog.log("auth: refreshing access token (forced: \(forceRefresh), expired at: \(t.expiresAt.map { "\($0)" } ?? "unknown"))")
        do {
            try await tokenRequest([
                "grant_type": "refresh_token",
                "refresh_token": rt,
                "client_id": t.clientId,
                "resource": mcpURL,
            ], clientId: t.clientId)
        } catch {
            // The app and widget are separate processes. If the other one rotated the refresh
            // token first, ours is now spent: use the tokens it saved instead of failing.
            if let fresh = load(), fresh.refreshToken != rt, let at = fresh.accessToken {
                DebugLog.log("auth: refresh failed but the other process already refreshed; using its token")
                return at
            }
            DebugLog.log("auth: refresh failed: \(error.localizedDescription)")
            throw error
        }
        guard let at = load()?.accessToken else { throw OAuthError.notSignedIn }
        return at
    }

    private static func tokenRequest(_ form: [String: String], clientId: String) async throws {
        var req = URLRequest(url: URL(string: tokenURL)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = form.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&").data(using: .utf8)
        let json = try await send(req)
        guard let access = json["access_token"] as? String else {
            throw OAuthError.server("no access_token in token response")
        }
        var t = load() ?? Tokens(clientId: clientId)
        t.clientId = clientId
        t.accessToken = access
        if let r = json["refresh_token"] as? String { t.refreshToken = r }
        if let exp = (json["expires_in"] as? NSNumber)?.doubleValue {
            t.expiresAt = Date().addingTimeInterval(exp)
        }
        save(t)
    }

    private static func send(_ req: URLRequest) async throws -> [String: Any] {
        var req = req
        req.httpShouldHandleCookies = false
        let path = req.url?.path ?? "?"
        let body = req.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        DebugLog.log("auth → \(req.httpMethod ?? "GET") \(path) body: \(body)")
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await cookielessSession.data(for: req)
        } catch {
            DebugLog.log("auth ✗ \(path) network error: \(error.localizedDescription)")
            throw error
        }
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        let ray = http?.value(forHTTPHeaderField: "cf-ray").map { " cf-ray=\($0)" } ?? ""
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if path.hasSuffix("/token") && (200..<300).contains(code) {
            // Never log a token response body, only which fields came back.
            DebugLog.log("auth ← \(code) \(path)\(ray) fields: \(json.keys.sorted().joined(separator: ", ")), expires_in: \(json["expires_in"] ?? "n/a")")
        } else {
            DebugLog.log("auth ← \(code) \(path)\(ray) body: \(DebugLog.snippet(data))")
        }
        guard (200..<300).contains(code) else {
            let msg = (json["error_description"] as? String) ?? (json["error"] as? String)
                ?? String(decoding: data, as: UTF8.self)
            throw OAuthError.server("HTTP \(code): \(msg)")
        }
        return json
    }

    private static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<n).map { _ in chars.randomElement()! })
    }
}

/// A URLSession that never stores or sends cookies. Arbitrack's auth server (Better Auth) rejects
/// POSTs that carry a cookie but no Origin header with 403 MISSING_OR_NULL_ORIGIN, its CSRF guard
/// for browsers. A native app has no use for cookies, so it sends none.
public let cookielessSession: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.httpCookieAcceptPolicy = .never
    config.timeoutIntervalForRequest = 25
    return URLSession(configuration: config)
}()

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
