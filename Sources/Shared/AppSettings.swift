import Foundation
import Security

/// What the signing tool (Xcode, Sideloadly, AltStore, xtool…) actually granted this build,
/// read from the embedded.mobileprovision file it puts inside the app (and inside the widget).
public enum Provisioning {
    public static let profile: [String: Any]? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let raw = try? Data(contentsOf: url) else { return nil }
        // The profile is a signed (CMS) blob with a plain XML plist inside it.
        let text = String(decoding: raw, as: UTF8.self)
        guard let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>") else { return nil }
        let xml = Data(text[start.lowerBound..<end.upperBound].utf8)
        return (try? PropertyListSerialization.propertyList(from: xml, format: nil)) as? [String: Any]
    }()

    static var entitlements: [String: Any] { profile?["Entitlements"] as? [String: Any] ?? [:] }

    public static var appGroups: [String] {
        entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    public static var keychainGroups: [String] {
        entitlements["keychain-access-groups"] as? [String] ?? []
    }

    public static var teamID: String? {
        (profile?["TeamIdentifier"] as? [String])?.first
            ?? (profile?["ApplicationIdentifierPrefix"] as? [String])?.first
    }
}

/// The App Group shared by the app and the widget. Sideloading tools rename IDs (Sideloadly made the
/// bundle "dev.pnlwidget.app.<TEAMID>"), so instead of guessing, use a group that is actually
/// provisioned and whose container opens.
public let appGroupID: String = {
    var candidates = Provisioning.appGroups.filter { $0.lowercased().contains("pnlwidget") }
    candidates += Provisioning.appGroups
    var id = Bundle.main.bundleIdentifier ?? "dev.pnlwidget.app"
    if Bundle.main.bundlePath.hasSuffix(".appex"), let dot = id.lastIndex(of: ".") {
        id = String(id[..<dot])   // widget "<app id>.widget" -> app id
    }
    candidates += ["group.dev.pnlwidget.app", "group." + id]
    for g in candidates where FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) != nil {
        return g
    }
    return candidates.first ?? "group.dev.pnlwidget.app"
}()

/// Storage shared by the app and the widget.
/// 1. App Group (normal case).
/// 2. If the sideloading tool didn't provision an App Group: a shared Keychain access group, if the
///    signature allows one (free-account profiles usually allow "<TEAMID>.*").
/// 3. Otherwise this process's own storage (the widget then can't see the app's data).
public enum SharedStore {
    public enum Backend: String { case appGroup = "App Group", keychain = "shared Keychain", local = "local only (NOT shared)" }

    public static let backend: Backend = {
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil {
            return .appGroup
        }
        if keychainGroup != nil { return .keychain }
        return .local
    }()

    /// A keychain access group that both app and widget can use, found by test-writing to it.
    public static let keychainGroup: String? = {
        var candidates: [String] = []
        for g in Provisioning.keychainGroups {
            candidates.append(g.hasSuffix("*") ? String(g.dropLast()) + "dev.pnlwidget.shared" : g)
        }
        if let team = Provisioning.teamID { candidates.append("\(team).dev.pnlwidget.shared") }
        for g in candidates where keychainWorks(group: g) { return g }
        return nil
    }()

    private static let service = "dev.pnlwidget.shared"

    private static func keychainWorks(group: String) -> Bool {
        let probe = "probe".data(using: .utf8)!
        var q = baseQuery(key: "__probe", group: group)
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = probe
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    private static func baseQuery(key: String, group: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key,
         kSecAttrAccessGroup as String: group,
         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
    }

    private static var defaults: UserDefaults {
        backend == .appGroup ? (UserDefaults(suiteName: appGroupID) ?? .standard) : .standard
    }

    public static func data(forKey key: String) -> Data? {
        if backend == .keychain, let group = keychainGroup {
            var q = baseQuery(key: key, group: group)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
        }
        return defaults.data(forKey: key)
    }

    public static func set(_ data: Data?, forKey key: String) {
        if backend == .keychain, let group = keychainGroup {
            let q = baseQuery(key: key, group: group)
            SecItemDelete(q as CFDictionary)
            if let data {
                var add = q
                add[kSecValueData as String] = data
                SecItemAdd(add as CFDictionary, nil)
            }
            return
        }
        defaults.set(data, forKey: key)
    }
}

public enum StatsPeriod: String, CaseIterable, Codable, Identifiable {
    case day, month, lastMonth
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .day: return "Today"
        case .month: return "This Month"
        case .lastMonth: return "Last Month"
        }
    }
    /// Short uppercase tag for widgets.
    public var tag: String {
        switch self {
        case .day: return "TODAY"
        case .month: return "MONTH"
        case .lastMonth: return "LAST MO"
        }
    }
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

    public static func load() -> AppSettings {
        guard let data = SharedStore.data(forKey: key),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s
    }

    public func save() {
        if let data = try? JSONEncoder().encode(self) { SharedStore.set(data, forKey: Self.key) }
    }
}
