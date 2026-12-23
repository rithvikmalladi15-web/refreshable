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
    static let accent = color(0x3D3D3D, 0xD6D6D6)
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

/// Explains why there are no percentages and offers the next step.
struct LimitsNotice: View {
    @ObservedObject var store: Store
    let openPreferences: () -> Void

    var body: some View {
        if let problem = store.usage.limitsProblem {
            notice("\(problem) Send a message in Claude Code, then refresh.", action: "Refresh") { store.refresh() }
        } else if store.updated != nil && store.usage.session == nil && store.usage.weekly == nil {
            if !store.connected {
                notice("Connect Claude Code in Terminal to see your session and weekly limits.",
                       action: "Set up…", perform: openPreferences)
            } else if store.usage.limitsSaved != nil {
                notice("The last saved limits have reset. Send a message in Terminal, then refresh.",
                       action: "Refresh") { store.refresh() }
            } else {
                notice("Connected. Send a message in Claude Code in Terminal, then refresh.",
                       action: "Refresh") { store.refresh() }
            }
        }
    }

    private func notice(_ message: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform).buttonStyle(QuietStyle(filled: true)).font(.system(size: 12, weight: .medium))
        }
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

struct TokenRows: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Token use on this Mac").font(.system(size: 13, weight: .semibold))
            if store.updated != nil && store.usage.days.isEmpty {
                Text(store.usage.logProblem ?? "No usage in the last 30 days. Use Claude Code, then refresh.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            } else {
                row("Last 5 hours", store.usage.fiveHours)
                row("Last 7 days", store.usage.sevenDays)
                if let problem = store.usage.logProblem {
                    Text(problem).font(.system(size: 11)).foregroundStyle(Theme.amber)
                }
            }
        }
    }

    private func row(_ label: String, _ value: LocalTotals) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(store.updated == nil ? "…" : "\(compact(value.tokens)) tokens · \(value.requests) requests")
                .monospacedDigit().foregroundStyle(Theme.secondary)
        }
        .font(.system(size: 12))
    }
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
            VStack(alignment: .leading, spacing: 16) {
                LimitMeter(kind: .session, store: store, primary: true)
                LimitMeter(kind: .weekly, store: store)
                LimitsNotice(store: store) { open(.preferences) }
            }
            .padding(16)
            rule
            TokenRows(store: store).padding(16)
            rule
            RefreshControl(store: store).padding(.horizontal, 16).padding(.vertical, 8)
            rule
            HStack {
                Button("Open Refreshable") { open(.overview) }.buttonStyle(QuietStyle())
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
        Card { LimitMeter(kind: .session, store: store, primary: true) }
        Card { LimitMeter(kind: .weekly, store: store) }
        LimitsNotice(store: store) { store.pane = .preferences }
        TokenRows(store: store).padding(.top, 8)
    }

    @ViewBuilder private var history: some View {
        let days = store.usage.days
        if store.updated == nil {
            ProgressView("Reading logs…").controlSize(.small)
        } else if days.isEmpty {
            Text(store.usage.logProblem ?? "No usage in the last 30 days. Use Claude Code, then refresh.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
        } else {
            let top = max(days.map(\.totals.tokens).max() ?? 1, 1)
            Card {
                HStack {
                    Text("Last 30 days").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("Peak \(compact(top))").font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondary)
                }
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(days) { day in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(day.totals.tokens > 0 ? Theme.accent : Theme.border)
                            .frame(height: max(112 * day.totals.tokens / top, 2))
                            .frame(maxWidth: .infinity)
                            .help("\(day.date.formatted(date: .abbreviated, time: .omitted)): \(compact(day.totals.tokens)) tokens")
                            .accessibilityLabel(day.date.formatted(date: .abbreviated, time: .omitted))
                            .accessibilityValue("\(compact(day.totals.tokens)) tokens")
                    }
                }
                .frame(height: 112, alignment: .bottom).padding(.top, 16)
                HStack {
                    Text(days.first!.date.formatted(.dateTime.month().day()))
                    Spacer()
                    Text("Today")
                }
                .font(.system(size: 11)).foregroundStyle(Theme.secondary).padding(.top, 8)
            }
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
                Toggle("Max out savings", isOn: Binding(get: { store.saving }, set: { store.setSaving($0) }))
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
            Section("Data source") {
                LabeledContent("Token history") {
                    Text(store.usage.days.isEmpty ? "No logs" : "Claude Code logs")
                }
                LabeledContent("Plan limits") {
                    Button(store.connected ? "Disconnect" : "Connect…") {
                        if store.connected { store.setConnected(false) } else { store.confirming = true }
                    }
                }
                note("Plan limits need Claude Code in Terminal on a Pro or Max plan.")
                if let error = store.connectionError { note(error) }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .tint(Theme.accent)
        .confirmationDialog("Connect to Claude Code?", isPresented: $store.confirming) {
            Button("Connect") { store.setConnected(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This adds a status line to ~/.claude/settings.json that saves your limit percentages on this Mac. A backup is kept, and Disconnect removes it.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Theme.secondary)
    }
}
