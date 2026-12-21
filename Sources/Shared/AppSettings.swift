import Foundation

/// The App Group shared by the app and the widget so both read the same settings and cached stats.
/// Derived at runtime as "group.<app bundle id>" because xtool rewrites bundle/group IDs when it
/// signs with a free Apple ID (e.g. XTL-<uuid>.dev.pnlwidget.app), so a hard-coded string would not match.
public let appGroupID: String = {
    var id = Bundle.main.bundleIdentifier ?? "dev.pnlwidget.app"
    // The widget's bundle id is "<app id>.<suffix>": strip the suffix to get the app's id.
    if Bundle.main.bundlePath.hasSuffix(".appex"), let dot = id.lastIndex(of: ".") {
        id = String(id[..<dot])
    }
    return "group." + id
}()

public enum StatsPeriod: String, CaseIterable, Codable, Identifiable {
    case day, month
    public var id: String { rawValue }
    public var label: String { self == .day ? "Today" : "This Month" }
}

public enum ConnectionMode: String, CaseIterable, Codable, Identifiable {
    /// Talk to an MCP server (JSON-RPC over Streamable HTTP) and call a stats tool.
    case mcp
    /// GET <url>?period=day|month and read a JSON body like {"profit":..,"revenue":..,"loss":..,"units":..}.
    case json
    public var id: String { rawValue }
    public var label: String { self == .mcp ? "MCP server" : "Plain JSON" }
}

public struct AppSettings: Codable, Equatable {
    public var mode: ConnectionMode = .mcp
    /// Arbitrack's hosted MCP server (OAuth sign-in). Editable in the app.
    public var serverURL: String = ArbitrackOAuth.mcpURL
    public var apiKey: String = ""
    public var authHeader: String = "Authorization"
    public var toolName: String = "get_pnl_summary"
    /// Period is DAY by default, as requested.
    public var period: StatsPeriod = .day
    public var currencySymbol: String = "$"

    public init() {}

    private static let key = "settings.v1"
    private static var defaults: UserDefaults { UserDefaults(suiteName: appGroupID) ?? .standard }

    public static func load() -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s
    }

    public func save() {
        if let data = try? JSONEncoder().encode(self) { Self.defaults.set(data, forKey: Self.key) }
    }
}
