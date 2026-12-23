import AppKit
import SwiftUI

// MARK: Shared style

enum Theme {
    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let background = color(0xFFFFFF, 0x191918)
    static let surface = color(0xFFFFFF, 0x242423)
    static let text = color(0x0A0A0A, 0xF0EFEB)
    static let secondary = color(0x6B6B6B, 0xA3A19B)
    static let border = color(0xE6E6E6, 0x383835)
    static let accent = color(0x5B3DF5, 0x8B74FF)
    static let wash = color(0xF5F7FA, 0x242423)
    static let shades: [Color] = [color(0x5B3DF5, 0x8B74FF), color(0xFF4D8D, 0xFF6FA3),
                                  color(0xFF9F1C, 0xFFB04A), color(0x00C2A8, 0x2AD4BD)]
    static let amber = color(0x96600A, 0xE5AE55)
    static let red = color(0xB3342A, 0xFF7A6B)
}

enum Level {
    case normal, near, reached
    init(_ percent: Double, threshold: Int) {
        self = percent >= 100 ? .reached : percent >= Double(threshold) ? .near : .normal
    }
    var color: Color { self == .normal ? Theme.accent : self == .near ? Theme.amber : Theme.red }
}

final class Hover: ObservableObject { @Published var on = false }

/// Quiet button with hover and pressed states.
struct QuietStyle: ButtonStyle {
    var selected = false
    var filled = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, style: self) }

    private struct Face: View {
        let configuration: Configuration
        let style: QuietStyle
        @StateObject private var hover = Hover()
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let strength = configuration.isPressed ? 0.14 : hover.on ? 0.08 : style.selected ? 0.07 : style.filled ? 0.045 : 0
            configuration.label
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Theme.text.opacity(strength), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .opacity(enabled ? 1 : 0.45)
                .onHover { hover.on = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: strength)
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
            .shadow(color: .black.opacity(0.04), radius: 2, y: 1)
    }
}

/// The Refreshable mark: two connected nodes chasing each other round a loop.
struct Mark: View {
    var size: CGFloat = 16
    var body: some View {
        Canvas { ctx, s in
            let u = s.width / 24, centre = CGPoint(x: 12 * u, y: 12 * u)
            for (from, to) in [(187.0, 322.0), (7.0, 142.0)] {
                var arc = Path()
                arc.addArc(center: centre, radius: 8 * u, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
                ctx.stroke(arc, with: .color(Theme.text), style: StrokeStyle(lineWidth: 2.4 * u, lineCap: .round))
            }
            for (x, y) in [(18.5, 7.5), (5.5, 16.5)] {
                ctx.fill(Path(ellipseIn: CGRect(x: (x - 2.9) * u, y: (y - 2.9) * u, width: 5.8 * u, height: 5.8 * u)),
                         with: .color(Theme.text))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

func compact(_ n: Double) -> String {
    n.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
}

// MARK: Shared components

struct LimitMeter: View {
    enum Kind { case session, weekly }
    let kind: Kind
    @ObservedObject var store: Store
    var primary = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var window: LimitWindow? { kind == .session ? store.usage.session : store.usage.weekly }
    private var title: String { kind == .session ? "Current session" : "This week" }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let level = window.map { Level($0.percent, threshold: store.threshold) } ?? .normal
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if let window {
                        Text("\(Int(window.percent.rounded()))% used")
                            .font(.system(size: primary ? 26 : 15, weight: .medium)).monospacedDigit()
                            .foregroundStyle(level == .normal ? Theme.text : level.color)
                    } else {
                        Text(store.updated == nil ? "Loading…" : "Unavailable")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.border)
                        Capsule().fill(level.color).frame(width: geo.size.width * (window?.percent ?? 0) / 100)
                    }
                }
                .frame(height: primary ? 6 : 4)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: window)
                if let window {
                    HStack {
                        Text(resetText(window.resets, now: context.date))
                        Spacer()
                        switch level {
                        case .normal: Text("\(100 - Int(window.percent.rounded()))% left")
                        case .near: Text("Near limit · \(100 - Int(window.percent.rounded()))% left")
                        case .reached: Text("Limit reached")
                        }
                    }
                    .font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(level == .normal ? Theme.secondary : level.color)
                    if level == .reached {
                        Text(kind == .session ? "You can carry on when the session resets."
                                              : "You can carry on when the week resets.")
                            .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func resetText(_ date: Date, now: Date) -> String {
        if kind == .weekly { return "Resets \(date.formatted(.dateTime.weekday(.wide).hour().minute()))" }
        let minutes = max(Int(date.timeIntervalSince(now) / 60), 0)
        return minutes >= 60 ? "Resets in \(minutes / 60) hr \(minutes % 60) min" : "Resets in \(minutes) min"
    }
}

/// "Updated 4:32:10 PM", with a spinner while reading and a tick just after.
struct RefreshControl: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if store.loading { Text("Refreshing…") }
                else if store.justRefreshed { Label("Refreshed", systemImage: "checkmark") }
                else if let updated = store.updated { Text("Updated \(updated.formatted(date: .omitted, time: .standard))") }
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondary)
            Spacer(minLength: 8)
            Button { store.refresh() } label: {
                HStack(spacing: 4) {
                    ZStack {
                        if store.loading { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .frame(width: 14, height: 14)
                    Text("Refresh")
                }
            }
            .buttonStyle(QuietStyle(filled: true))
            .font(.system(size: 12))
            .keyboardShortcut("r")
            .disabled(store.loading)
            .help("Read the latest usage (⌘R)")
        }
    }
}

/// Big figures: what was used in each window.
struct Totals: View {
    @ObservedObject var store: Store
    var month = false

    var body: some View {
        if store.updated != nil && store.usage.days.isEmpty {
            Text(store.usage.logProblem ?? "No usage in the last 30 days. Use Claude Code, then refresh.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    tile("Last 5 hours", store.usage.fiveHours)
                    tile("Last 7 days", store.usage.sevenDays)
                    if month { tile("Last 30 days", store.usage.month) }
                }
                if let problem = store.usage.logProblem {
                    Text(problem).font(.system(size: 11)).foregroundStyle(Theme.amber)
                }
            }
        }
    }

    private func tile(_ label: String, _ value: LocalTotals) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            Text(store.updated == nil ? "…" : compact(value.tokens))
                .font(.system(size: 28, weight: .bold)).tracking(-0.8).monospacedDigit()
            Text("\(value.requests) requests").font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(Theme.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.wash, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// One bar per day, today darkest.
struct DayChart: View {
    let days: [Day]
    var height: CGFloat = 112

    var body: some View {
        let top = max(days.map(\.totals.tokens).max() ?? 1, 1)
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(days) { day in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(day.totals.tokens == 0 ? Theme.border
                              : Theme.accent.opacity(day.id == days.last?.id ? 1 : 0.4))
                        .frame(height: max(height * day.totals.tokens / top, 2))
                        .frame(maxWidth: .infinity)
                        .help("\(day.date.formatted(date: .abbreviated, time: .omitted)): \(compact(day.totals.tokens)) tokens")
                        .accessibilityLabel(day.date.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue("\(compact(day.totals.tokens)) tokens")
                }
            }
            .frame(height: height, alignment: .bottom)
            HStack {
                Text(days.first?.date.formatted(.dateTime.month().day()) ?? "")
                Spacer()
                Text("Today")
            }
            .font(.system(size: 10)).foregroundStyle(Theme.secondary)
        }
    }
}

/// Which models the last 30 days went to.
struct ModelSplit: View {
    let models: [ModelUse]

    private var rows: [ModelUse] {
        guard models.count > 4 else { return models }
        return models.prefix(3) + [ModelUse(id: "other", tokens: models.dropFirst(3).reduce(0) { $0 + $1.tokens })]
    }

    var body: some View {
        let total = max(rows.reduce(0) { $0 + $1.tokens }, 1)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, model in
                        Theme.shades[i].frame(width: max((geo.size.width - 6) * model.tokens / total, 3))
                    }
                }
            }
            .frame(height: 14).clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, model in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.shades[i]).frame(width: 8, height: 8)
                    Text(model.name)
                    Spacer()
                    Text("\(compact(model.tokens))").foregroundStyle(Theme.secondary)
                    Text((model.tokens / total).formatted(.percent.precision(.fractionLength(0))))
                        .frame(width: 36, alignment: .trailing)
                }
                .font(.system(size: 12)).monospacedDigit()
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// What can honestly be said about savings: a before and after, and repeated reads.
struct Savings: View {
    let usage: Usage
    var brief = false
    private let enough = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            saved
            if !brief { Text(usage.repeats == 0
                 ? "No repeated reads in \(usage.toolCalls.formatted()) tool calls, last 30 days."
                 : "\(usage.repeats.formatted()) of \(usage.toolCalls.formatted()) tool calls repeated an earlier read, last 30 days.")
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @ViewBuilder private var saved: some View {
        if usage.saveSince == nil {
            note("Turn on save mode to compare before and after.")
        } else if usage.sinceSave.requests < enough || usage.beforeSave.requests < enough {
            note("Savings not measured yet: \(usage.sinceSave.requests) of \(enough) requests in new chats.")
        } else {
            let change = usage.sinceSave.average / max(usage.beforeSave.average, 1) - 1
            figure(abs(change).formatted(.percent.precision(.fractionLength(0))) + (change <= 0 ? " less" : " more"),
                   "re-read per request with save mode: \(compact(usage.sinceSave.average)) tokens, was \(compact(usage.beforeSave.average)). The work differs, so this isn't proof.")
        }
    }

    private func figure(_ value: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .bold))
            note(text)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Says "connected" only when Claude Code has really run the app's script.
struct ConnectionRow: View {
    @ObservedObject var store: Store
    /// The menu bar panel can't hold a dialog, so it opens the window instead.
    var open: (() -> Void)?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Text(detail(now: context.date)).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if !store.connected {
                    Button("Connect…") { if let open { open() } else { store.confirming = true } }
                        .buttonStyle(QuietStyle(filled: true)).font(.system(size: 12, weight: .medium))
                }
            }
        }
        .confirmationDialog("Connect to Claude Code?", isPresented: $store.confirming) {
            Button("Connect") { store.setConnected(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This adds two hooks and a status line to ~/.claude/settings.json. They run one small script on this Mac. A backup is kept, and Disconnect removes them.")
        }
    }

    private var proven: Bool { store.connected && store.usage.lastSeen != nil }
    private var color: Color { proven ? Color.green : store.connected ? Theme.amber : Theme.border }
    private var title: String {
        proven ? "Connected to Claude Code" : store.connected ? "Waiting for Claude Code" : "Not connected"
    }
    private func detail(now: Date) -> String {
        if let error = store.connectionError { return error }
        if !store.connected { return "Claude Code doesn't know about this app yet." }
        guard let seen = store.usage.lastSeen else { return "Set up. Send a message in a new session." }
        if now.timeIntervalSince(seen) < 60 { return "Heard from it just now." }
        return "Last heard from it \(seen.formatted(.relative(presentation: .numeric)))."
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 13, weight: .semibold)) }
}

// MARK: Menu bar panel

struct PanelView: View {
    @ObservedObject var store: Store
    @Environment(\.openWindow) private var openWindow
    private var rule: some View { Theme.border.frame(height: 1) }

    private func open(_ pane: Pane) {
        store.pane = pane
        NSApp.activate()
        openWindow(id: "main")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Mark()
                Text("Refreshable").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { open(.preferences) } label: { Image(systemName: "gearshape") }
                    .buttonStyle(QuietStyle())
                    .keyboardShortcut(",")
                    .help("Preferences (⌘,)")
                    .accessibilityLabel("Preferences")
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
            rule
            ConnectionRow(store: store) { open(.overview) }.padding(.horizontal, 16).padding(.vertical, 12)
            rule
            VStack(alignment: .leading, spacing: 16) {
                Totals(store: store)
                if !store.usage.days.isEmpty {
                    DayChart(days: store.usage.days, height: 48)
                    ModelSplit(models: store.usage.models)
                }
            }
            .padding(16)
            if store.usage.session != nil || store.usage.weekly != nil {
                rule
                VStack(alignment: .leading, spacing: 12) {
                    LimitMeter(kind: .session, store: store)
                    LimitMeter(kind: .weekly, store: store)
                }
                .padding(16)
            }
            rule
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(get: { store.saving }, set: { store.setSaving($0) })) {
                    HStack { SectionTitle("Save mode"); Spacer() }
                }
                .toggleStyle(.switch).controlSize(.small)
                if let error = store.saverError {
                    Text(error).font(.system(size: 11)).foregroundStyle(Theme.amber)
                }
                Savings(usage: store.usage, brief: true)
            }
            .padding(16)
            rule
            HStack {
                Button("Open") { open(.overview) }.buttonStyle(QuietStyle())
                Button("Refresh") { store.refresh() }.buttonStyle(QuietStyle()).keyboardShortcut("r")
                    .disabled(store.loading)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(QuietStyle()).keyboardShortcut("q")
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8).padding(.vertical, 8)
        }
        .frame(width: 360)
        .foregroundStyle(Theme.text)
        .background(Theme.background)
        .tint(Theme.accent)
        .onAppear { store.refresh() }
    }
}

// MARK: Main window

struct MainView: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Mark()
                    Text("Refreshable").font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 8).padding(.bottom, 16)
                ForEach(Array(Pane.allCases.enumerated()), id: \.element) { index, pane in
                    Button { store.pane = pane } label: {
                        HStack(spacing: 8) {
                            Image(systemName: pane.symbol).frame(width: 16)
                            Text(pane.rawValue)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(QuietStyle(selected: store.pane == pane))
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    .accessibilityAddTraits(store.pane == pane ? .isSelected : [])
                    .help("\(pane.rawValue) (⌘\(index + 1))")
                }
                Spacer()
            }
            .font(.system(size: 13))
            .padding(8).padding(.top, 8)
            .frame(width: 184)
            Theme.border.frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(store.pane.rawValue).font(.system(size: 17, weight: .semibold))
                    .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 8)
                switch store.pane {
                case .overview: page { overview }
                case .history: page { history }
                case .preferences: PreferencesView(store: store)
                }
                if store.pane != .preferences {
                    Theme.border.frame(height: 1)
                    RefreshControl(store: store).padding(.horizontal, 24).padding(.vertical, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 660, minHeight: 480)
        .foregroundStyle(Theme.text)
        .background(Theme.background)
        .tint(Theme.accent)
    }

    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content() }
                .padding(.horizontal, 24).padding(.vertical, 8)
                .frame(maxWidth: 640, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var overview: some View {
        Card { ConnectionRow(store: store) }
        Totals(store: store, month: true)
        if !store.usage.days.isEmpty {
            Card {
                SectionTitle("Every day, last 30").padding(.bottom, 12)
                DayChart(days: store.usage.days)
            }
            Card {
                SectionTitle("By model").padding(.bottom, 12)
                ModelSplit(models: store.usage.models)
            }
            Card {
                SectionTitle("Savings").padding(.bottom, 10)
                Savings(usage: store.usage)
            }
        }
        if store.usage.session != nil || store.usage.weekly != nil {
            Card {
                SectionTitle("Plan limits").padding(.bottom, 12)
                VStack(spacing: 16) {
                    LimitMeter(kind: .session, store: store, primary: true)
                    LimitMeter(kind: .weekly, store: store)
                }
            }
        }
        Text("Weighted estimates from Claude Code logs on this Mac. They are not your plan limit.")
            .font(.system(size: 11)).foregroundStyle(Theme.secondary)
    }

    @ViewBuilder private var history: some View {
        let days = store.usage.days
        if store.updated == nil {
            ProgressView("Reading logs…").controlSize(.small)
        } else if days.isEmpty {
            Text(store.usage.logProblem ?? "No usage in the last 30 days. Use Claude Code, then refresh.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
        } else {
            Card { DayChart(days: days, height: 140) }
            VStack(spacing: 0) {
                ForEach(days.reversed().filter { $0.totals.requests > 0 }) { day in
                    HStack {
                        Text(day.date.formatted(.dateTime.weekday(.abbreviated).month().day()))
                        Spacer()
                        Text("\(day.totals.requests) \(day.totals.requests == 1 ? "request" : "requests")").foregroundStyle(Theme.secondary)
                        Text(compact(day.totals.tokens)).frame(width: 64, alignment: .trailing)
                    }
                    .font(.system(size: 12)).monospacedDigit()
                    .padding(.vertical, 8)
                    Theme.border.frame(height: 1)
                }
            }
            Text("Weighted estimates from Claude Code logs on this Mac. They are not your plan limit.")
                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: Preferences

struct PreferencesView: View {
    @ObservedObject var store: Store

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: Binding(get: { store.launchAtLogin }, set: { store.launchAtLogin = $0 }))
                Picker("Refresh every", selection: $store.interval) {
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                }
                Picker("Appearance", selection: $store.look) {
                    ForEach(Look.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Menu bar shows", selection: $store.style) {
                    ForEach(MenuBarStyle.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Section("Save usage") {
                Toggle("Save mode", isOn: Binding(get: { store.saving }, set: { store.setSaving($0) }))
                note("Summarises a chat at 200k tokens. Command output over 6,000 characters is saved to a file and Claude sees a short preview. Claude may forget or miss some detail. Changes ~/.claude/settings.json for new sessions. The saving is an estimate, not yet measured.")
                if let error = store.saverError { note(error) }
            }
            Section("Usage alerts") {
                Toggle("Notify me near a limit", isOn: $store.notify)
                Picker("Near means", selection: $store.threshold) {
                    ForEach([70, 80, 90], id: \.self) { Text("\($0)% used").tag($0) }
                }
                if let error = store.notificationError { note(error) }
            }
            Section("Claude Code") {
                ConnectionRow(store: store)
                if store.connected { Button("Disconnect") { store.setConnected(false) } }
                LabeledContent("Token history") {
                    Text(store.usage.days.isEmpty ? "No logs" : "Claude Code logs")
                }
                note("Plan limits show only from Claude Code in Terminal on a Pro or Max plan.")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .tint(Theme.accent)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Theme.secondary)
    }
}
