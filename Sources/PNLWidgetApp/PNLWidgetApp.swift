import SwiftUI
import WidgetKit
import AuthenticationServices
import Shared

@main
struct PNLWidgetApp: App {
    var body: some Scene {
        WindowGroup {
            DashboardView().preferredColorScheme(.dark)
        }
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    @State private var settings = AppSettings.load()
    @State private var stats: PNLStats?
    @State private var status: String?
    @State private var busy = false
    @State private var signedIn = ArbitrackOAuth.isSignedIn
    @State private var showSettings = false
    @Environment(\.webAuthenticationSession) private var webAuth

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background(net: stats?.net).ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.6), value: stats?.net ?? 0 >= 0)

                ScrollView {
                    VStack(spacing: 18) {
                        periodToggle
                        if signedIn || !settings.apiKey.isEmpty {
                            heroCard
                            statGrid
                            pastMonthsLink
                            footer
                        } else {
                            signInCard
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .refreshable { await refresh() }
            }
            .navigationTitle("PNL")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill").foregroundStyle(Theme.inkSoft)
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(settings: $settings, signedIn: $signedIn, signIn: signIn)
                    .presentationDetents([.large])
            }
            .onChange(of: settings) { _, new in
                new.save()
                WidgetCenter.shared.reloadAllTimelines()
            }
            .onChange(of: settings.period) { _, _ in
                stats = PNLStats.cached(for: settings.period)
                Task { await refresh() }
            }
            .task {
                let info = Bundle.main.infoDictionary ?? [:]
                DebugLog.log("app: launched v\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?")), signed in \(signedIn), storage \(SharedStore.backend.rawValue), group \(appGroupID)")
                stats = PNLStats.cached(for: settings.period)
                if signedIn { await refresh() }
            }
        }
        .tint(Theme.profit)
    }

    // MARK: Pieces

    private var pastMonthsLink: some View {
        NavigationLink {
            PastMonthsView(settings: settings)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "calendar")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.units)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.units.opacity(0.16)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Past months").font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    Text("Net, ROI and units for the last 12 months")
                        .font(.system(size: 12)).foregroundStyle(Theme.inkFaint)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.inkFaint)
            }
            .padding(14)
            .glassCard()
        }
        .buttonStyle(.plain)
    }

    private var periodToggle: some View {
        HStack(spacing: 4) {
            ForEach(StatsPeriod.allCases) { p in
                Button {
                    withAnimation(.spring(duration: 0.3)) { settings.period = p }
                } label: {
                    Text(p.label)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(settings.period == p ? Color.black : Theme.inkSoft)
                        .background {
                            if settings.period == p {
                                Capsule().fill(Color.white)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("NET PROFIT " + settings.period.label.uppercased())
                    .font(.system(size: 11, weight: .bold)).tracking(1.4)
                    .foregroundStyle(Theme.inkFaint)
                Spacer()
                if busy { ProgressView().controlSize(.small).tint(Theme.inkSoft) }
            }
            if let s = stats {
                Text(money(s.net, settings.currencySymbol))
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.tint(for: s.net))
                    .minimumScaleFactor(0.4).lineLimit(1)
                    .contentTransition(.numericText(value: s.net))
                HStack(spacing: 8) {
                    PercentPill("ROI", s.roi, size: 14)
                    PercentPill("Margin", s.margin, size: 14)
                }
                KeepBar(made: s.made, lost: s.lost).padding(.top, 6)
                if let ex = s.excludedRevenue {
                    LeftOutNote(amount: ex, currency: settings.currencySymbol)
                }
            } else {
                Text(busy ? "Loading…" : "No data yet")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var statGrid: some View {
        HStack(spacing: 12) {
            statTile("Made", stats.map { money($0.made, settings.currencySymbol, compact: true) } ?? "--",
                     "arrow.up.right", Theme.profit)
            statTile("Lost", stats.map { money($0.lost, settings.currencySymbol, compact: true) } ?? "--",
                     "arrow.down.right", Theme.loss)
            statTile("Units", stats.map { "\($0.units)" } ?? "--", "shippingbox.fill", Theme.units)
        }
    }

    private func statTile(_ label: String, _ value: String, _ icon: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold)).foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(Circle().fill(color.opacity(0.16)))
            VStack(alignment: .leading, spacing: 2) {
                Text(label.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1)
                    .foregroundStyle(Theme.inkFaint)
                Text(value).font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.5)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var footer: some View {
        VStack(spacing: 6) {
            if let status {
                Text(status).font(.footnote).foregroundStyle(Theme.loss.opacity(0.9))
                    .multilineTextAlignment(.center).textSelection(.enabled)
                CopyReportButton(compact: true).tint(Theme.inkSoft)
            }
            if let s = stats {
                Text("Updated \(s.fetchedAt.formatted(date: .omitted, time: .shortened)) · pull to refresh")
                    .font(.footnote).foregroundStyle(Theme.inkFaint)
            }
            Text("Add the widget: long-press your Home Screen → + → PNL")
                .font(.caption).foregroundStyle(Theme.inkFaint).padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    private var signInCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.profit)
                .frame(width: 84, height: 84)
                .background(Circle().fill(Theme.profit.opacity(0.14)))
            Text("Connect Arbitrack").font(.system(size: 24, weight: .bold, design: .rounded))
            Text("Sign in with the Arbitrack account whose numbers you want on the widget. You log in on Arbitrack's own page; this app never sees the password.")
                .font(.subheadline).foregroundStyle(Theme.inkSoft).multilineTextAlignment(.center)
            Button {
                Task { await signIn() }
            } label: {
                HStack {
                    if busy { ProgressView().tint(.black) }
                    Text("Sign in with Arbitrack").font(.system(size: 16, weight: .bold, design: .rounded))
                }
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .foregroundStyle(.black)
                .background(Capsule().fill(Theme.profit))
            }
            .disabled(busy)
            if let status {
                Text(status).font(.footnote).foregroundStyle(Theme.loss).multilineTextAlignment(.center)
                    .textSelection(.enabled)
                CopyReportButton(compact: true).tint(Theme.inkSoft)
            }
        }
        .padding(24)
        .glassCard()
        .padding(.top, 30)
    }

    // MARK: Actions

    private func refresh() async {
        busy = true
        defer { busy = false }
        let requested = settings.period
        do {
            let fresh = try await StatsFetcher.fetch(settings: settings)
            // Tapping between periods quickly: ignore answers for a period no longer selected.
            guard requested == settings.period else { return }
            withAnimation(.spring(duration: 0.5)) { stats = fresh }
            status = nil
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // A cancelled request just means the screen moved on: not an error worth showing.
            if StatsFetcher.isCancellation(error) || requested != settings.period { return }
            stats = PNLStats.cached(for: settings.period)
            status = error.localizedDescription
        }
    }

    func signIn() async {
        busy = true
        defer { busy = false }
        do {
            let pending = try await ArbitrackOAuth.beginSignIn()
            DebugLog.log("sign-in: opening Arbitrack login page \(pending.url.host ?? "")\(pending.url.path)")
            let callback = try await webAuth.authenticate(
                using: pending.url,
                callbackURLScheme: ArbitrackOAuth.callbackScheme,
                preferredBrowserSession: .shared)
            try await ArbitrackOAuth.finishSignIn(pending, callback: callback)
            DebugLog.log("sign-in: done, tokens saved")
            withAnimation { signedIn = true }
            status = nil
        } catch {
            DebugLog.log("sign-in: FAILED \(String(describing: error))")
            status = error.localizedDescription
            return
        }
        busy = false
        await refresh()
    }
}

// MARK: - Settings sheet

struct SettingsView: View {
    @Binding var settings: AppSettings
    @Binding var signedIn: Bool
    let signIn: () async -> Void
    @State private var tools: [MCPClient.Tool] = []
    @State private var status: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if signedIn {
                        Label("Signed in to Arbitrack", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(Theme.profit)
                        Button("Sign out", role: .destructive) {
                            ArbitrackOAuth.signOut()
                            signedIn = false
                            WidgetCenter.shared.reloadAllTimelines()
                        }
                    } else {
                        Button("Sign in with Arbitrack") { Task { await signIn() } }
                    }
                } header: { Text("Account") } footer: {
                    Text("Read-only: the app only calls Arbitrack's get_pnl_summary tool.")
                }

                Section {
                    TextField("Tool name", text: $settings.toolName)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.body.monospaced())
                    Button(busy ? "Checking…" : "Check connection & list tools") {
                        Task { await loadTools() }
                    }
                    .disabled(busy)
                    ForEach(tools) { tool in
                        Button { settings.toolName = tool.name } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tool.name).font(.callout.monospaced())
                                    if !tool.description.isEmpty {
                                        Text(tool.description).font(.caption)
                                            .foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                                Spacer()
                                if tool.name == settings.toolName {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.profit)
                                }
                            }
                        }
                        .tint(.primary)
                    }
                    if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                } header: { Text("Stats tool") }

                Section("Display") {
                    TextField("Currency symbol", text: $settings.currencySymbol)
                }

                Section {
                    NavigationLink {
                        DebugLogView()
                    } label: {
                        Label("Debug log", systemImage: "ladybug")
                    }
                    CopyReportButton()
                } header: { Text("Troubleshooting") } footer: {
                    Text("Copy the report and paste it to whoever is helping you. Passwords never touch this app, and tokens and login codes are blanked out of the log.")
                }

                Section {
                    DisclosureGroup("Advanced") {
                        Picker("Type", selection: $settings.mode) {
                            ForEach(ConnectionMode.allCases) { Text($0.label).tag($0) }
                        }
                        TextField("Server URL", text: $settings.serverURL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.URL)
                        SecureField("Manual token (overrides sign-in)", text: $settings.apiKey)
                        TextField("Auth header", text: $settings.authHeader)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Reset to Arbitrack defaults") {
                            let period = settings.period
                            settings = AppSettings()
                            settings.period = period
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func loadTools() async {
        busy = true
        defer { busy = false }
        do {
            let client = try MCPClient(settings: settings)
            try await client.connect()
            tools = try await client.listTools()
            if !tools.contains(where: { $0.name == settings.toolName }),
               let guess = tools.first(where: { t in
                   let s = (t.name + " " + t.description).lowercased()
                   return ["pnl", "p&l", "profit"].contains { s.contains($0) }
               }) {
                settings.toolName = guess.name
            }
            status = tools.isEmpty ? "Connected, but the server lists no tools." : "Connected ✓"
        } catch {
            status = error.localizedDescription
        }
    }
}

// MARK: - Past months

struct PastMonthsView: View {
    let settings: AppSettings
    @State private var rows: [Date: Result<PNLStats, Error>] = [:]

    /// The 12 months before this one, newest first (Pacific time, like Arbitrack).
    private var months: [Date] {
        let cal = StatsFetcher.arbitrackCalendar
        let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: Date()))!
        return (1...12).compactMap { cal.date(byAdding: .month, value: -$0, to: thisMonth) }
    }

    var body: some View {
        ZStack {
            Theme.background(net: nil).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(months, id: \.self) { m in row(m) }
                }
                .padding(20)
            }
        }
        .navigationTitle("Past months")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // One month at a time, newest first, so the top rows fill in quickly.
            for m in months where rows[m] == nil {
                do {
                    rows[m] = .success(try await StatsFetcher.fetchMonth(settings: settings, month: m))
                } catch {
                    if StatsFetcher.isCancellation(error) { return }
                    rows[m] = .failure(error)
                }
            }
        }
    }

    private func title(_ m: Date) -> String {
        let f = DateFormatter()
        f.timeZone = StatsFetcher.arbitrackTimeZone
        f.dateFormat = "MMMM yyyy"
        return f.string(from: m)
    }

    @ViewBuilder
    private func row(_ m: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title(m)).font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                Spacer()
                switch rows[m] {
                case .success(let s):
                    Text(money(s.net, settings.currencySymbol))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.tint(for: s.net))
                case .failure:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                case nil:
                    ProgressView().controlSize(.small).tint(Theme.inkSoft)
                }
            }
            switch rows[m] {
            case .success(let s):
                HStack(spacing: 6) {
                    PercentPill("ROI", s.roi, size: 11)
                    PercentPill("Margin", s.margin, size: 11)
                    Spacer()
                    Text("↑\(money(s.made, settings.currencySymbol, compact: true))  ↓\(money(s.lost, settings.currencySymbol, compact: true))  \(s.units) sold")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.inkSoft).lineLimit(1).minimumScaleFactor(0.7)
                }
                KeepBar(made: s.made, lost: s.lost)
                if let ex = s.excludedRevenue {
                    LeftOutNote(amount: ex, currency: settings.currencySymbol)
                }
            case .failure(let e):
                Text(e.localizedDescription).font(.footnote).foregroundStyle(Theme.loss).lineLimit(2)
            case nil:
                EmptyView()
            }
        }
        .padding(14)
        .glassCard()
    }
}

/// "+$412.00 in sales not counted: no buy cost entered in Arbitrack".
struct LeftOutNote: View {
    let amount: Double
    let currency: String
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle.fill").foregroundStyle(.yellow.opacity(0.85))
            Text("\(money(amount, currency)) in sales not counted: Arbitrack leaves out sales with no buy cost entered (and FBM orders waiting on a label). Add buy costs in Arbitrack to include them.")
                .foregroundStyle(Theme.inkSoft)
        }
        .font(.system(size: 11, weight: .medium))
        .padding(.top, 4)
    }
}

// MARK: - Debug log

/// One-tap "copy the whole debug report" button; shows "Copied" for a moment.
struct CopyReportButton: View {
    var compact = false
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = DebugLog.report()
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : "Copy debug report",
                  systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(compact ? .footnote.weight(.semibold) : .body)
        }
    }
}

struct DebugLogView: View {
    @State private var text = ""

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(text.isEmpty ? "Log is empty." : text)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                Color.clear.frame(height: 1).id("bottom")
            }
            .onAppear {
                text = DebugLog.report()
                DispatchQueue.main.async { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .navigationTitle("Debug log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }
                Menu {
                    Button("Copy") { UIPasteboard.general.string = text }
                    Button("Refresh") { text = DebugLog.report() }
                    Button("Clear log", role: .destructive) {
                        DebugLog.clear()
                        text = DebugLog.report()
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
}

// MARK: - Styling helper

extension View {
    func glassCard() -> some View {
        background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                )
        )
    }
}
