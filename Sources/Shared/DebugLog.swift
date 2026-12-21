import Foundation
import UIKit

/// A small debug log shared by the app and the widget (stored in the App Group container when it's
/// available). Passwords never pass through the app; tokens, codes and secrets are redacted before
/// anything is written, so the log is safe to paste into a chat.
public enum DebugLog {
    private static let queue = DispatchQueue(label: "pnlwidget.debuglog")
    private static let maxLines = 600

    /// True when the App Group container works, i.e. the app and widget can share data.
    public static var appGroupWorks: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil
    }

    private static var fileURL: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("debug.log")
    }

    private static var source: String {
        Bundle.main.bundlePath.hasSuffix(".appex") ? "widget" : "app"
    }

    public static func log(_ message: String) {
        let line = "\(timestamp()) [\(source)] \(redact(message))\n"
        #if DEBUG
        print(line, terminator: "")
        #endif
        queue.async {
            var text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
            text += line
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count > maxLines {
                text = lines.suffix(maxLines).joined(separator: "\n")
            }
            try? text.write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }

    public static func read() -> String {
        queue.sync { (try? String(contentsOf: fileURL, encoding: .utf8)) ?? "" }
    }

    public static func clear() {
        queue.sync { try? FileManager.default.removeItem(at: fileURL) }
    }

    /// Header with the context needed to debug, followed by the log. This is what Copy/Share sends.
    public static func report() -> String {
        let s = AppSettings.load()
        let info = Bundle.main.infoDictionary ?? [:]
        let tokens = ArbitrackOAuth.load()
        var head = "=== PNL Widget debug report ===\n"
        head += "time: \(timestamp())\n"
        head += "app: \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?")), bundle \(Bundle.main.bundleIdentifier ?? "?")\n"
        head += "iOS: \(UIDevice.current.systemVersion), \(UIDevice.current.model)\n"
        head += "app group: \(appGroupID) -> \(appGroupWorks ? "OK" : "NOT AVAILABLE")\n"
        head += "shared storage: \(SharedStore.backend.rawValue)\(SharedStore.keychainGroup.map { " (\($0))" } ?? "")"
        head += SharedStore.backend == .local ? " -> widget CAN'T see app data\n" : " -> widget can see app data\n"
        head += "provisioning: profile \(Provisioning.profile == nil ? "missing" : "found"), team \(Provisioning.teamID ?? "?"), "
        head += "app groups \(Provisioning.appGroups), keychain groups \(Provisioning.keychainGroups)\n"
        head += "keychain: default group \(SharedStore.defaultKeychainGroup ?? "none"), tests \(SharedStore.keychainProbeResults)\n"
        head += "bundle path: \(Bundle.main.bundleURL.lastPathComponent), widget inside app: "
        head += "\(FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("PlugIns/PNLStatsWidget.appex").path))\n"
        head += "signed in: \(ArbitrackOAuth.isSignedIn), client registered: \(tokens?.clientId != nil), "
        head += "refresh token: \(tokens?.refreshToken != nil), access expires: \(tokens?.expiresAt.map { timestamp($0) } ?? "n/a")\n"
        head += "mode: \(s.mode.rawValue), server: \(s.serverURL), tool: \(s.toolName), period: \(s.period.rawValue), manual token: \(!s.apiKey.isEmpty)\n"
        head += "=== log (oldest first) ===\n"
        return head + read()
    }

    // MARK: Helpers

    private static func timestamp(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS ZZZZZ"
        return f.string(from: date)
    }

    private static let redactions: [(NSRegularExpression, String)] = {
        let patterns: [(String, String)] = [
            // Any JWT, anywhere (also catches tokens cut off mid-string): eyJ....eyJ....sig
            (#"eyJ[A-Za-z0-9_\-]+(\.[A-Za-z0-9_\-]*){0,2}"#, "<redacted-jwt>"),
            // JSON fields with secrets, including values cut off before the closing quote
            // (escaped quotes too, for JSON nested inside a JSON string).
            (#"\\?"(access_token|refresh_token|id_token|code_verifier|client_secret|token|password)\\?"\s*:\s*\\?"[^"\\]*(\\?"|$)"#,
             "\"$1\":\"<redacted>\""),
            // Form / query params: code=abc&... -> code=<redacted>
            (#"\b(access_token|refresh_token|id_token|code|code_verifier|client_secret|state|code_challenge)=[^&\s"]+"#,
             "$1=<redacted>"),
            // Authorization headers
            (#"(?i)bearer\s+[A-Za-z0-9\-\._~\+/=]+"#, "Bearer <redacted>"),
        ]
        return patterns.compactMap { p in
            (try? NSRegularExpression(pattern: p.0)).map { ($0, p.1) }
        }
    }()

    static func redact(_ s: String) -> String {
        var out = s
        for (re, template) in redactions {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                              withTemplate: template)
        }
        return out
    }

    /// First `max` characters of a response body, for the log. Redacts BEFORE truncating, so a
    /// secret can never survive by being cut in half.
    public static func snippet(_ data: Data, max: Int = 400) -> String {
        let text = redact(String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\n", with: " "))
        return text.count > max ? String(text.prefix(max)) + "…" : text
    }
}
