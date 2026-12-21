import Foundation

/// Minimal Model Context Protocol client over "Streamable HTTP" (JSON-RPC 2.0 POSTs,
/// responses either plain JSON or an SSE stream). Enough to initialize, list tools and call one.
public final class MCPClient {
    public enum MCPError: LocalizedError {
        case badURL
        case http(Int, String)
        case rpc(String)
        case noResult
        case toolError(String)

        public var errorDescription: String? {
            switch self {
            case .badURL: return "The MCP server URL is not valid."
            case .http(let code, let body): return "HTTP \(code): \(body.prefix(200))"
            case .rpc(let msg): return "MCP error: \(msg)"
            case .noResult: return "The MCP server returned no result."
            case .toolError(let msg): return "Tool error: \(msg.prefix(300))"
            }
        }
    }

    private let url: URL
    private var apiKey: String
    private let authHeader: String
    private let useOAuth: Bool
    private var sessionId: String?
    private var protocolVersion = "2025-06-18"
    private var nextId = 1
    private let session: URLSession

    public init(settings: AppSettings) throws {
        guard let url = URL(string: settings.serverURL.trimmingCharacters(in: .whitespaces)),
              url.scheme?.hasPrefix("http") == true else { throw MCPError.badURL }
        self.url = url
        self.apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.authHeader = settings.authHeader.trimmingCharacters(in: .whitespaces)
        // No manual token entered -> use the Arbitrack OAuth sign-in.
        self.useOAuth = self.apiKey.isEmpty
        self.session = cookielessSession
    }

    // MARK: - Public API

    public func connect() async throws {
        if useOAuth { apiKey = try await ArbitrackOAuth.validAccessToken() }
        do {
            try await initialize()
        } catch MCPError.http(let code, _) where code == 401 && useOAuth {
            // Token was rejected: refresh once and retry.
            apiKey = try await ArbitrackOAuth.validAccessToken(forceRefresh: true)
            sessionId = nil
            try await initialize()
        }
    }

    private func initialize() async throws {
        let result = try await request(method: "initialize", params: [
            "protocolVersion": "2025-06-18",
            "capabilities": [String: Any](),
            "clientInfo": ["name": "PNLWidget", "version": "1.0"],
        ])
        // Use whatever version the server negotiated for every later request.
        if let v = result["protocolVersion"] as? String { protocolVersion = v }
        try await notify(method: "notifications/initialized")
    }

    public struct Tool: Identifiable, Hashable {
        public var id: String { name }
        public let name: String
        public let description: String
        public let argumentNames: [String]
    }

    public func listTools() async throws -> [Tool] {
        var tools: [[String: Any]] = []
        var cursor: String?
        repeat {
            let result = try await request(method: "tools/list",
                                           params: cursor.map { ["cursor": $0] } ?? [:])
            tools += result["tools"] as? [[String: Any]] ?? []
            cursor = result["nextCursor"] as? String
        } while cursor != nil && tools.count < 500
        return tools.compactMap { t in
            guard let name = t["name"] as? String else { return nil }
            let props = ((t["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]) ?? [:]
            return Tool(name: name,
                        description: t["description"] as? String ?? "",
                        argumentNames: props.keys.sorted())
        }
    }

    /// Calls a tool and returns the parsed JSON payload (structuredContent if present,
    /// otherwise the text content parsed as JSON, otherwise `["text": ...]`).
    public func callTool(name: String, arguments: [String: Any]) async throws -> Any {
        let result = try await request(method: "tools/call", params: [
            "name": name,
            "arguments": arguments,
        ])
        let texts = (result["content"] as? [[String: Any]] ?? [])
            .compactMap { $0["text"] as? String }
        if result["isError"] as? Bool == true {
            throw MCPError.toolError(texts.joined(separator: "\n"))
        }
        if let structured = result["structuredContent"] { return structured }
        for text in texts {
            if let data = text.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
               !(json is String) {
                return json
            }
        }
        return ["text": texts.joined(separator: "\n")]
    }

    // MARK: - Transport

    private func makeRequest(body: [String: Any]) throws -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        if !apiKey.isEmpty {
            let header = authHeader.isEmpty ? "Authorization" : authHeader
            let value = (header.lowercased() == "authorization" && !apiKey.lowercased().hasPrefix("bearer "))
                ? "Bearer \(apiKey)" : apiKey
            req.setValue(value, forHTTPHeaderField: header)
        }
        if let sessionId { req.setValue(sessionId, forHTTPHeaderField: "Mcp-Session-Id") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private func notify(method: String) async throws {
        let req = try makeRequest(body: ["jsonrpc": "2.0", "method": method])
        _ = try? await session.data(for: req)
    }

    private func request(method: String, params: [String: Any]) async throws -> [String: Any] {
        let id = nextId
        nextId += 1
        let req = try makeRequest(body: ["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        let paramText = (try? JSONSerialization.data(withJSONObject: params))
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
        DebugLog.log("mcp → \(method) \(url.host ?? "")\(url.path) params: \(paramText.prefix(200)) auth: \(apiKey.isEmpty ? "none" : "bearer")")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            DebugLog.log("mcp ✗ \(method) network error: \(error.localizedDescription)")
            throw error
        }
        let http = response as? HTTPURLResponse
        if let sid = http?.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionId = sid }
        let status = http?.statusCode ?? 0
        let text = String(decoding: data, as: UTF8.self)
        DebugLog.log("mcp ← \(status) \(method) [\(http?.value(forHTTPHeaderField: "Content-Type") ?? "")] body: \(DebugLog.snippet(data, max: method == "tools/call" ? 1500 : 400))")
        guard (200..<300).contains(status) else { throw MCPError.http(status, text) }

        // Collect candidate JSON-RPC messages from either a JSON body or SSE "data:" lines.
        var messages: [[String: Any]] = []
        let contentType = http?.value(forHTTPHeaderField: "Content-Type") ?? ""
        if contentType.contains("text/event-stream") || text.hasPrefix("event:") || text.hasPrefix("data:") {
            var buffer = ""
            for line in text.components(separatedBy: .newlines) {
                if line.hasPrefix("data:") {
                    buffer += line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                } else if line.isEmpty, !buffer.isEmpty {
                    if let obj = Self.parse(buffer) { messages.append(obj) }
                    buffer = ""
                }
            }
            if !buffer.isEmpty, let obj = Self.parse(buffer) { messages.append(obj) }
        } else if let obj = Self.parse(text) {
            messages.append(obj)
        }

        guard let msg = messages.first(where: { ($0["id"] as? Int) == id }) ?? messages.last else {
            throw MCPError.noResult
        }
        if let err = msg["error"] as? [String: Any] {
            throw MCPError.rpc(err["message"] as? String ?? "unknown")
        }
        guard let result = msg["result"] as? [String: Any] else { throw MCPError.noResult }
        return result
    }

    private static func parse(_ s: String) -> [String: Any]? {
        guard let data = s.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
