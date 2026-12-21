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

    /// What each keychain group test returned (for the debug report), e.g. "ABC.*=ok".
    public private(set) static var keychainProbeResults: [String] = []

    /// The keychain group iOS assigns when the app doesn't name one: the first entry of the
    /// signature's keychain-access-groups (or the app's own ID if there is none).
    public static let defaultKeychainGroup: String? = {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: "__probe_default"]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data("probe".utf8)
        add[kSecReturnAttributes as String] = true
        var out: CFTypeRef?
        guard SecItemAdd(add as CFDictionary, &out) == errSecSuccess,
              let attrs = out as? [String: Any] else { return nil }
        SecItemDelete(base as CFDictionary)
        return attrs[kSecAttrAccessGroup as String] as? String
    }()

    /// A keychain access group that both app and widget can use, found by test-writing to it.
    /// Paid/shared certificates (muacert etc., signed with KSign/ESign/Feather) usually allow only
    /// the literal catch-all group "TEAMID.*" and no App Groups. iOS matches access groups as exact
    /// strings, so the literal "TEAMID.*" is a group the app and the widget can both use.
    public static let keychainGroup: String? = {
        var candidates: [String] = []
        for g in Provisioning.keychainGroups {
            candidates.append(g)                                   // literal, e.g. "TEAMID.*"
            if g.hasSuffix("*") { candidates.append(String(g.dropLast()) + "dev.pnlwidget.shared") }
        }
        if let team = Provisioning.teamID {
            candidates += ["\(team).*", "\(team).dev.pnlwidget.shared"]
        }
        // The default group is shared only when it isn't this bundle's own ID (app and widget differ).
        if let d = defaultKeychainGroup, !d.hasSuffix(Bundle.main.bundleIdentifier ?? "\u{0}") {
            candidates.append(d)
        }
        var seen = Set<String>()
        for g in candidates where seen.insert(g).inserted {
            let status = keychainProbe(group: g)
            keychainProbeResults.append("\(g)=\(status == errSecSuccess ? "ok" : "err \(status)")")
            if status == errSecSuccess { return g }
        }
        return nil
    }()

    private static let service = "dev.pnlwidget.shared"

    private static func keychainProbe(group: String) -> OSStatus {
        var q = baseQuery(key: "__probe", group: group)
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = Data("probe".utf8)
        return SecItemAdd(q as CFDictionary, nil)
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
