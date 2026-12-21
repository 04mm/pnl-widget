import Foundation

public struct PNLStats: Codable, Equatable {
    public var made: Double      // revenue / money in
    public var lost: Double      // losses / money out (positive number)
    public var net: Double       // profit (made - lost unless the server says otherwise)
    public var units: Int        // units sold
    public var period: StatsPeriod
    public var fetchedAt: Date
    /// Percentage points (42 = 42%), as Arbitrack reports them. Nil if the server didn't send one
    /// and it couldn't be worked out.
    public var roiPct: Double? = nil
    public var marginPct: Double? = nil
    /// Sales Arbitrack left out of profit (no buy cost entered, or FBM orders waiting on a label).
    public var excludedRevenue: Double? = nil

    public static let placeholder = PNLStats(made: 1240.50, lost: 310.25, net: 930.25, units: 42,
                                             period: .day, fetchedAt: Date(), roiPct: 142, marginPct: 75)

    // MARK: Cache shared with the widget

    private static let cacheKey = "stats.cache.v1"

    public static func cached(for period: StatsPeriod) -> PNLStats? {
        guard let data = SharedStore.data(forKey: cacheKey + period.rawValue) else { return nil }
        return try? JSONDecoder().decode(PNLStats.self, from: data)
    }

    public func cache() {
        if let data = try? JSONEncoder().encode(self) {
            SharedStore.set(data, forKey: Self.cacheKey + period.rawValue)
        }
    }
}

/// "$1,234.50" / "-$310.25"; compact ("$12.4k") when `compact` is true.
public func money(_ value: Double, _ symbol: String, compact: Bool = false) -> String {
    let sign = value < 0 ? "-" : ""
    let v = abs(value)
    if compact && v >= 10_000 {
        return "\(sign)\(symbol)\(String(format: "%.1fk", v / 1000))"
    }
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.minimumFractionDigits = 2
    f.maximumFractionDigits = 2
    return "\(sign)\(symbol)\(f.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v))"
}

// MARK: - Fetching

public enum StatsFetcher {
    public enum FetchError: LocalizedError {
        case unrecognized(String)
        public var errorDescription: String? {
            if case .unrecognized(let s) = self {
                return "Couldn't find profit/revenue/loss/units in the response: \(s.prefix(300))"
            }
            return nil
        }
    }

    /// Fetches the period chosen in settings and caches it for the widget.
    public static func fetch(settings: AppSettings) async throws -> PNLStats {
        let r = range(for: settings.period)
        return try await fetch(settings: settings, start: r.start, end: r.end, period: settings.period, cache: true)
    }

    /// Fetches any month (first day of `month`'s month through its last day, or today if that's sooner).
    /// Used by the Past months screen; not cached.
    public static func fetchMonth(settings: AppSettings, month: Date) async throws -> PNLStats {
        let cal = arbitrackCalendar
        let start = cal.date(from: cal.dateComponents([.year, .month], from: month))!
        let last = cal.date(byAdding: DateComponents(month: 1, day: -1), to: start)!
        return try await fetch(settings: settings, start: start, end: min(last, Date()),
                               period: .month, cache: false)
    }

    private static func fetch(settings: AppSettings, start: Date, end: Date,
                              period: StatsPeriod, cache: Bool) async throws -> PNLStats {
        let args = ["startDate": ymd(start), "endDate": ymd(end)]
        DebugLog.log("fetch: start (\(period.rawValue) \(args["startDate"]!)..\(args["endDate"]!), tool \(settings.toolName))")
        do {
            let stats = try await fetchInner(settings: settings, arguments: args, period: period, cache: cache)
            DebugLog.log("fetch: ok net=\(stats.net) made=\(stats.made) lost=\(stats.lost) units=\(stats.units) roi=\(stats.roiPct.map { "\($0)" } ?? "nil") margin=\(stats.marginPct.map { "\($0)" } ?? "nil") leftOutSales=\(stats.excludedRevenue.map { "\($0)" } ?? "0")")
            return stats
        } catch {
            DebugLog.log(isCancellation(error) ? "fetch: cancelled (screen changed, harmless)"
                                               : "fetch: FAILED \(error.localizedDescription)")
            throw error
        }
    }

    /// True for "the request was cancelled because the screen moved on", which isn't a real error.
    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let u = error as? URLError, u.code == .cancelled { return true }
        return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
    }

    private static func fetchInner(settings: AppSettings, arguments: [String: Any],
                                   period: StatsPeriod, cache: Bool) async throws -> PNLStats {
        let payload: Any
        switch settings.mode {
        case .mcp:
            let client = try MCPClient(settings: settings)
            try await client.connect()
            payload = try await client.callTool(name: settings.toolName, arguments: arguments)
        case .json:
            payload = try await fetchJSON(settings: settings)
        }
        guard var stats = parse(payload, period: period) else {
            let raw = (try? JSONSerialization.data(withJSONObject: payload)).map { String(decoding: $0, as: UTF8.self) }
                ?? String(describing: payload)
            throw FetchError.unrecognized(raw)
        }
        stats.fetchedAt = Date()
        if cache { stats.cache() }
        return stats
    }

    /// Arbitrack's days are America/Los_Angeles, so "today" and months are computed there.
    public static let arbitrackTimeZone = TimeZone(identifier: "America/Los_Angeles")!

    public static var arbitrackCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = arbitrackTimeZone
        return cal
    }

    /// get_pnl_summary takes {"startDate": "yyyy-MM-dd", "endDate": "yyyy-MM-dd"}, both inclusive.
    /// Day = today..today, This Month = 1st..today, Last Month = whole previous month.
    static func range(for period: StatsPeriod) -> (start: Date, end: Date) {
        let cal = arbitrackCalendar
        let now = Date()
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: now))!
        switch period {
        case .day: return (cal.startOfDay(for: now), now)
        case .month: return (monthStart, now)
        case .lastMonth:
            let start = cal.date(byAdding: .month, value: -1, to: monthStart)!
            let end = cal.date(byAdding: .day, value: -1, to: monthStart)!
            return (start, end)
        }
    }

    static func ymd(_ d: Date) -> String {
        let f = DateFormatter()
        f.calendar = arbitrackCalendar
        f.timeZone = arbitrackTimeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func fetchJSON(settings: AppSettings) async throws -> Any {
        guard var comps = URLComponents(string: settings.serverURL.trimmingCharacters(in: .whitespaces)) else {
            throw MCPClient.MCPError.badURL
        }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "period", value: settings.period.rawValue))
        comps.queryItems = items
        guard let url = comps.url else { throw MCPClient.MCPError.badURL }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let key = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            let header = settings.authHeader.isEmpty ? "Authorization" : settings.authHeader
            req.setValue(header.lowercased() == "authorization" && !key.lowercased().hasPrefix("bearer ")
                         ? "Bearer \(key)" : key, forHTTPHeaderField: header)
        }
        let (data, resp) = try await cookielessSession.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw MCPClient.MCPError.http(code, String(decoding: data, as: UTF8.self))
        }
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    // MARK: Lenient parsing

    private static let madeKeys = ["revenue", "made", "gross", "sales", "income", "total_revenue", "totalrevenue", "gross_sales", "grosssales"]
    private static let lostKeys = ["lost", "loss", "losses", "total_loss", "totalloss", "expenses", "costs", "cost", "fees", "refunds"]
    private static let netKeys  = ["net", "profit", "pnl", "net_profit", "netprofit", "total_profit", "totalprofit", "netpnl"]
    private static let unitKeys = ["units", "units_sold", "unitssold", "sold", "quantity", "qty", "items_sold", "itemssold", "orders", "sales_count", "salescount"]

    /// Parses get_pnl_summary's documented shape first, then falls back to a lenient key search.
    public static func parse(_ payload: Any, period: StatsPeriod) -> PNLStats? {
        if let s = parseArbitrack(payload, period: period) { return s }
        return parseLenient(payload, period: period)
    }

    /// get_pnl_summary fields:
    ///   netProfitBreakdown.{revenue, cogs, amazonFees, amazonAdjustments, operatingExpenses, netProfit}
    ///   revenue.unitsSold, revenue.totalOrders
    /// The five breakdown buckets are signed and sum to netProfit, so
    /// "made" = revenue, "lost" = revenue - netProfit (all costs, fees, adjustments, expenses).
    static func parseArbitrack(_ payload: Any, period: StatsPeriod) -> PNLStats? {
        // Find the object holding netProfitBreakdown, even if the server wraps it (e.g. {"summary": {...}}).
        func find(_ v: Any) -> [String: Any]? {
            if let d = v as? [String: Any] {
                if d["netProfitBreakdown"] is [String: Any] { return d }
                for child in d.values { if let r = find(child) { return r } }
            } else if let a = v as? [Any] {
                for child in a { if let r = find(child) { return r } }
            }
            return nil
        }
        guard let root = find(payload),
              let b = root["netProfitBreakdown"] as? [String: Any],
              let revenue = b["revenue"].flatMap(number),
              let net = b["netProfit"].flatMap(number) else { return nil }
        let units = ((root["revenue"] as? [String: Any])?["unitsSold"]).flatMap(number) ?? 0
        // profit.netMargin and profit.roi are already in percentage points (per Arbitrack's docs).
        let profit = root["profit"] as? [String: Any]
        var margin = profit?["netMargin"].flatMap(number)
        var roi = profit?["roi"].flatMap(number)
        if margin == nil, revenue != 0 { margin = net / revenue * 100 }
        if roi == nil, let cogs = b["cogs"].flatMap(number), cogs != 0 { roi = net / abs(cogs) * 100 }
        // "Sales with no buy cost and FBM orders still waiting on a label are left out of every
        // bucket" (Arbitrack). Keep the amount so the app can say so instead of just showing $0 made.
        let ex = b["excludedFromProfit"] as? [String: Any]
        let excluded = (ex?["revenueWithNoBuyCost"].flatMap(number) ?? 0)
            + (ex?["fbmAwaitingLabelRevenue"].flatMap(number) ?? 0)
        return PNLStats(made: revenue, lost: revenue - net, net: net, units: Int(units),
                        period: period, fetchedAt: Date(), roiPct: roi, marginPct: margin,
                        excludedRevenue: excluded > 0 ? excluded : nil)
    }

    /// Walks any JSON shape looking for familiar key names (case/underscore-insensitive).
    static func parseLenient(_ payload: Any, period: StatsPeriod) -> PNLStats? {
        var flat: [String: Double] = [:]
        flatten(payload, into: &flat)
        if flat.isEmpty, let dict = payload as? [String: Any], let text = dict["text"] as? String {
            scrapeText(text, into: &flat)
        }
        func first(_ keys: [String]) -> Double? {
            for k in keys { if let v = flat[normalize(k)] { return v } }
            return nil
        }
        let made = first(madeKeys)
        let lost = first(lostKeys).map(abs)
        let net = first(netKeys)
        let units = first(unitKeys)
        guard made != nil || lost != nil || net != nil || units != nil else { return nil }
        let m = made ?? ((net ?? 0) + (lost ?? 0))
        let l = lost ?? max(0, m - (net ?? m))
        return PNLStats(made: m, lost: l, net: net ?? (m - l), units: Int(units ?? 0),
                        period: period, fetchedAt: Date())
    }

    private static func normalize(_ k: String) -> String {
        k.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    private static func flatten(_ value: Any, into out: inout [String: Double]) {
        if let dict = value as? [String: Any] {
            for (k, v) in dict {
                let key = normalize(k)
                if out[key] == nil, let n = number(v) { out[key] = n }
                flatten(v, into: &out)
            }
        } else if let arr = value as? [Any] {
            arr.forEach { flatten($0, into: &out) }
        }
    }

    private static func number(_ v: Any) -> Double? {
        // Note: `v is Bool` is also true for a JSON 0 or 1 (NSNumber bridging), which made a
        // revenue of exactly 0 look "missing". Check for a real boolean instead.
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        if let s = v as? String {
            let cleaned = s.filter { "0123456789.-".contains($0) }
            return cleaned.isEmpty ? nil : Double(cleaned)
        }
        return nil
    }

    /// Fallback for servers that answer with prose like "Profit: $120.50, Units sold: 4".
    private static func scrapeText(_ text: String, into out: inout [String: Double]) {
        for line in text.components(separatedBy: CharacterSet(charactersIn: "\n,;")) {
            let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let n = number(parts[1]) else { continue }
            out[normalize(parts[0].trimmingCharacters(in: .whitespaces))] = n
        }
    }
}
