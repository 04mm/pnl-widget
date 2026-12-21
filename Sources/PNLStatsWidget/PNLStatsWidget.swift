import SwiftUI
import WidgetKit
import Shared

struct PNLEntry: TimelineEntry {
    let date: Date
    let stats: PNLStats?
    let currency: String
    let error: String?
}

struct PNLProvider: TimelineProvider {
    func placeholder(in context: Context) -> PNLEntry {
        PNLEntry(date: Date(), stats: .placeholder, currency: "$", error: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (PNLEntry) -> Void) {
        let settings = AppSettings.load()
        let cached = PNLStats.cached(for: settings.period)
        completion(PNLEntry(date: Date(), stats: cached ?? (context.isPreview ? .placeholder : nil),
                            currency: settings.currencySymbol, error: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PNLEntry>) -> Void) {
        Task {
            let settings = AppSettings.load()
            DebugLog.log("widget: timeline refresh (family \(context.family), storage \(SharedStore.backend.rawValue), group \(appGroupID), signed in \(ArbitrackOAuth.isSignedIn))")
            var stats: PNLStats?
            var error: String?
            do {
                stats = try await StatsFetcher.fetch(settings: settings)
            } catch let e {
                // Fall back to the last good numbers, but not yesterday's numbers for "Today".
                if let cached = PNLStats.cached(for: settings.period),
                   settings.period != .day || Calendar.current.isDateInToday(cached.fetchedAt) {
                    stats = cached
                }
                error = e.localizedDescription
            }
            let entry = PNLEntry(date: Date(), stats: stats, currency: settings.currencySymbol, error: error)
            // Ask for a refresh in 15 minutes (iOS decides the real cadence), and always
            // just after midnight so "Today" resets.
            let next = min(Date().addingTimeInterval(15 * 60),
                           Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400)).addingTimeInterval(60))
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }
}

// MARK: - Views

struct PNLWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PNLEntry

    var body: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryRectangular: rectangular
        case .accessoryCircular: circular
        default:
            Group {
                if let s = entry.stats {
                    if family == .systemSmall { small(s) } else { medium(s) }
                } else {
                    empty
                }
            }
            .foregroundStyle(Theme.ink)
            .containerBackground(for: .widget) { Theme.background(net: entry.stats?.net) }
        }
    }

    // MARK: Home screen

    private func small(_ s: PNLStats) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar(s)
            Spacer(minLength: 4)
            netText(s, size: 28)
            HStack(spacing: 4) {
                PercentPill("ROI", s.roi, size: 10)
                PercentPill("MGN", s.margin, size: 10)
            }
            .padding(.top, 2)
            KeepBar(made: s.made, lost: s.lost).padding(.top, 6)
            Spacer(minLength: 6)
            HStack(spacing: 0) {
                miniStat("arrow.up.right", money(s.made, entry.currency, compact: true), Theme.profit)
                Spacer(minLength: 4)
                miniStat("arrow.down.right", money(s.lost, entry.currency, compact: true), Theme.loss)
            }
            HStack(spacing: 4) {
                Image(systemName: "shippingbox.fill").font(.system(size: 9)).foregroundStyle(Theme.units)
                Text("\(s.units) sold").font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
            }
            .padding(.top, 3)
        }
    }

    private func medium(_ s: PNLStats) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                topBar(s)
                Spacer(minLength: 4)
                Text("NET PROFIT").font(.system(size: 9, weight: .semibold)).tracking(1.2)
                    .foregroundStyle(Theme.inkFaint)
                netText(s, size: 34)
                HStack(spacing: 5) {
                    PercentPill("ROI", s.roi, size: 11)
                    PercentPill("Margin", s.margin, size: 11)
                }
                .padding(.top, 2)
                Spacer(minLength: 6)
                KeepBar(made: s.made, lost: s.lost)
            }
            VStack(spacing: 6) {
                tile("Made", money(s.made, entry.currency, compact: true), "arrow.up.right", Theme.profit)
                tile("Lost", money(s.lost, entry.currency, compact: true), "arrow.down.right", Theme.loss)
                tile("Units sold", "\(s.units)", "shippingbox.fill", Theme.units)
            }
            .frame(width: 128)
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(Theme.profit)
                Text("PNL").font(.system(size: 13, weight: .bold, design: .rounded))
            }
            Spacer()
            Text(SharedStore.backend == .local ? "Widget can't see the app's data"
                 : entry.error == nil ? "Open the app to sign in" : "Couldn't load")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
            if SharedStore.backend == .local {
                Text("Sideloadly with a free Apple ID can't share data with widgets. Install with SideStore or AltStore instead.")
                    .font(.system(size: 10)).foregroundStyle(Theme.inkSoft).lineLimit(3)
            }
            if let e = entry.error, SharedStore.backend != .local {
                Text(e).font(.system(size: 10)).foregroundStyle(Theme.inkSoft).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Lock screen

    private var inline: some View {
        if let s = entry.stats {
            return Text("\(s.period.label) \(money(s.net, entry.currency, compact: true)) · \(s.units) sold")
        }
        return Text("PNL: open app")
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let s = entry.stats {
                Text(s.period.label.uppercased()).font(.system(size: 10, weight: .semibold))
                    .widgetAccentable()
                Text(money(s.net, entry.currency, compact: true))
                    .font(.system(size: 20, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                Text("ROI \(s.roi.map(pct) ?? "--")  MGN \(s.margin.map(pct) ?? "--")  \(s.units)u")
                    .font(.system(size: 11, weight: .medium, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text("PNL").font(.headline)
                Text("Open the app to sign in").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: (entry.stats?.net ?? 0) >= 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 10, weight: .bold))
                Text(entry.stats.map { money($0.net, entry.currency, compact: true) } ?? "--")
                    .font(.system(size: 12, weight: .bold, design: .rounded)).minimumScaleFactor(0.5)
                    .lineLimit(1).padding(.horizontal, 3)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    // MARK: Pieces

    private func topBar(_ s: PNLStats) -> some View {
        HStack(spacing: 4) {
            Text(s.period.tag)
                .font(.system(size: 9, weight: .bold)).tracking(0.8)
                .padding(.horizontal, 6).padding(.vertical, 2.5)
                .background(Capsule().fill(Color.white.opacity(0.12)))
            Spacer(minLength: 2)
            if entry.error != nil {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9))
                    .foregroundStyle(.yellow.opacity(0.85))
            }
            Text(s.fetchedAt, style: .time).font(.system(size: 9, weight: .medium))
                .foregroundStyle(Theme.inkFaint)
        }
    }

    private func netText(_ s: PNLStats, size: CGFloat) -> some View {
        Text(money(s.net, entry.currency, compact: true))
            .font(.system(size: size, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.tint(for: s.net))
            .minimumScaleFactor(0.45).lineLimit(1)
            .contentTransition(.numericText(value: s.net))
    }

    private func miniStat(_ icon: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 8, weight: .heavy)).foregroundStyle(color)
            Text(value).font(.system(size: 11, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    private func tile(_ label: String, _ value: String, _ icon: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
                .frame(width: 22, height: 22)
                .background(Circle().fill(color.opacity(0.16)))
            VStack(alignment: .leading, spacing: 0) {
                Text(label.uppercased()).font(.system(size: 8, weight: .semibold)).tracking(0.6)
                    .foregroundStyle(Theme.inkFaint)
                Text(value).font(.system(size: 14, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

struct PNLStatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PNLStatsWidget", provider: PNLProvider()) { entry in
            PNLWidgetView(entry: entry)
        }
        .configurationDisplayName("PNL")
        .description("Net profit, money made, money lost and units sold. Today by default; switch to monthly in the app.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

@main
struct PNLWidgetBundle: WidgetBundle {
    var body: some Widget { PNLStatsWidget() }
}
