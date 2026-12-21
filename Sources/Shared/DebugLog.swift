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
        head += "app group: \(appGroupID) -> \(appGroupWorks ? "OK (widget can share data)" : "NOT AVAILABLE (widget can't see app data)")\n"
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
            // JSON fields with secrets: "access_token":"abc" -> "access_token":"<redacted>"
            (#""(access_token|refresh_token|id_token|code_verifier|client_secret|token|password)"\s*:\s*"[^"]*""#,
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

    /// First `max` characters of a response body, for the log.
    public static func snippet(_ data: Data, max: Int = 400) -> String {
        let text = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\n", with: " ")
        return text.count > max ? String(text.prefix(max)) + "…" : text
    }
}
