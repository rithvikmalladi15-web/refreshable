import AppKit
import Foundation
import ServiceManagement
import UserNotifications

struct LimitWindow: Equatable {
    var percent: Double
    var resets: Date
}

struct LocalTotals: Equatable {
    var tokens: Double = 0
    var requests = 0
}

struct Usage: Equatable {
    var session: LimitWindow?
    var weekly: LimitWindow?
    var fiveHours = LocalTotals()
    var sevenDays = LocalTotals()
    var days: [Day] = []
    var month = LocalTotals()
    var models: [ModelUse] = []
    var logProblem: String?
    var limitsProblem: String?
    var limitsSaved: Date?
}

struct ModelUse: Identifiable, Equatable {
    var id: String
    var tokens: Double
    /// "claude-sonnet-5-5" reads as "Sonnet 5.5".
    var name: String {
        let parts = id.replacingOccurrences(of: "claude-", with: "").split(separator: "-").map(String.init)
        guard let family = parts.first else { return id }
        let version = parts.dropFirst().prefix { $0.count <= 2 && Int($0) != nil }.joined(separator: ".")
        return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
    }
}

struct Day: Identifiable, Equatable {
    var date: Date
    var totals = LocalTotals()
    var id: Date { date }
}

enum Paths {
    /// REFRESHABLE_HOME points tests at a throwaway folder.
    static let claude = ProcessInfo.processInfo.environment["REFRESHABLE_HOME"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    static let settings = claude.appendingPathComponent("settings.json")
    static let folder = claude.appendingPathComponent("refreshable")
    static let script = folder.appendingPathComponent("statusline.sh")
    static var snapshot: URL {
        if let p = ProcessInfo.processInfo.environment["REFRESHABLE_SNAPSHOT"] { return URL(fileURLWithPath: p) }
        return folder.appendingPathComponent("limits.json")
    }
}

enum Reader {
    static func read(now: Date = Date()) -> Usage {
        var usage = Usage()
        readLimits(into: &usage, now: now)
        readLogs(into: &usage, now: now)
        return usage
    }

    /// Plan limits saved by the status line script. A window that has reset is dropped, not guessed.
    static func readLimits(into usage: inout Usage, now: Date) {
        guard FileManager.default.fileExists(atPath: Paths.snapshot.path) else { return }
        guard let data = try? Data(contentsOf: Paths.snapshot),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            usage.limitsProblem = "The saved plan limits couldn't be read."
            return
        }
        usage.limitsSaved = try? Paths.snapshot.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        func window(_ key: String) -> LimitWindow? {
            guard let w = json[key] as? [String: Any],
                  let percent = w["used_percentage"] as? Double,
                  let epoch = w["resets_at"] as? Double else { return nil }
            let resets = Date(timeIntervalSince1970: epoch)
            return resets > now ? LimitWindow(percent: min(max(percent, 0), 100), resets: resets) : nil
        }
        usage.session = window("five_hour")
        usage.weekly = window("seven_day")
    }

    struct Record {
        var id: String
        var time: Date
        var weight: Double
        var model: String
    }

    /// Unchanged log files are not parsed twice. Only one refresh runs at a time.
    private nonisolated(unsafe) static var cache: [String: (stamp: Date, records: [Record])] = [:]

    /// What a cache read costs relative to new input, at published API prices (December 2026).
    private static func readRate(_ model: String) -> Double {
        let name = model.replacingOccurrences(of: "claude-", with: "")
        if ["fable-5-1", "fable-5-2"].contains(where: name.hasPrefix) { return 0.025 }
        if ["opus-5-5", "opus-5-6", "sonnet-5-5", "sonnet-5-6"].contains(where: name.hasPrefix) { return 0.05 }
        return 0.1
    }

    private static func parse(_ text: String) -> [Record] {
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var records: [Record] = []
        for line in text.split(separator: "\n") where line.contains("\"usage\"") {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let message = entry["message"] as? [String: Any],
                  let counts = message["usage"] as? [String: Any],
                  let id = message["id"] as? String,
                  message["model"] as? String != "<synthetic>",
                  let time = (entry["timestamp"] as? String).flatMap(stamp.date(from:)) else { continue }
            func n(_ k: String) -> Double { counts[k] as? Double ?? 0 }
            let hour = (counts["cache_creation"] as? [String: Any])?["ephemeral_1h_input_tokens"] as? Double ?? 0
            let weight = n("input_tokens") + (n("cache_creation_input_tokens") - hour) * 1.25 + hour * 2
                + n("cache_read_input_tokens") * readRate(message["model"] as? String ?? "") + n("output_tokens") * 5
            records.append(Record(id: id, time: time, weight: weight, model: message["model"] as? String ?? "unknown"))
        }
        return records
    }

    /// Token counts from Claude Code's logs. Weighted by typical API price ratios, so an estimate.
    static func readLogs(into usage: inout Usage, now: Date) {
        let root = Paths.claude.appendingPathComponent("projects")
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -29, to: today)!
        let weekAgo = now.addingTimeInterval(-7 * 86400), fiveAgo = now.addingTimeInterval(-5 * 3600)
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard FileManager.default.fileExists(atPath: root.path),
              let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else {
            usage.logProblem = "No Claude Code logs found on this Mac."
            return
        }
        var seen = Set<String>(), byDay: [Date: LocalTotals] = [:], byModel: [String: Double] = [:], unreadable = 0
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            let changed = (try? url.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            guard changed > start else { continue }
            if cache[url.path]?.stamp != changed {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { unreadable += 1; continue }
                cache[url.path] = (changed, parse(text))
            }
            for record in cache[url.path]?.records ?? [] where record.time >= start && seen.insert(record.id).inserted {
                let day = calendar.startOfDay(for: record.time)
                byDay[day, default: LocalTotals()].tokens += record.weight
                byDay[day, default: LocalTotals()].requests += 1
                usage.month.tokens += record.weight
                usage.month.requests += 1
                byModel[record.model, default: 0] += record.weight
                if record.time > weekAgo {
                    usage.sevenDays.tokens += record.weight
                    usage.sevenDays.requests += 1
                }
                if record.time > fiveAgo {
                    usage.fiveHours.tokens += record.weight
                    usage.fiveHours.requests += 1
                }
            }
        }
        usage.models = byModel.map { ModelUse(id: $0.key, tokens: $0.value) }.sorted { $0.tokens > $1.tokens }
        if unreadable > 0 { usage.logProblem = "\(unreadable) log files couldn't be read, so totals may be low." }
        if !byDay.isEmpty {
            usage.days = (0..<30).map {
                let date = calendar.date(byAdding: .day, value: $0, to: start)!
                return Day(date: date, totals: byDay[date] ?? LocalTotals())
            }
        }
    }
}

/// Adds or removes the status line entry that hands plan limits to this app.
enum Connection {
    struct Problem: LocalizedError {
        var errorDescription: String?
    }

    static var command: String { "\"\(Paths.script.path)\"" }

    static var isConnected: Bool {
        ((try? settings())?["statusLine"] as? [String: Any])?["command"] as? String == command
    }

    static func settings() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: Paths.settings.path) else { return [:] }
        let data = try Data(contentsOf: Paths.settings)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem(errorDescription: "settings.json isn't readable, so nothing was changed.")
        }
        return json
    }

    static func save(_ json: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: Paths.settings, options: .atomic)
    }

    static func connect() throws {
        var json = try settings()
        if json["statusLine"] != nil, !isConnected {
            throw Problem(errorDescription: "You already have a custom status line. It was left as it is.")
        }
        let files = FileManager.default
        try files.createDirectory(at: Paths.folder, withIntermediateDirectories: true)
        // Keeps only the rate_limits object. If it is absent, the last saved copy stays.
        let script = """
        #!/bin/sh
        dir="$HOME/.claude/refreshable"
        /usr/bin/plutil -extract rate_limits json -o "$dir/limits.tmp" - >/dev/null 2>&1 && mv "$dir/limits.tmp" "$dir/limits.json"
        exit 0
        """
        try script.write(to: Paths.script, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Paths.script.path)
        let backup = Paths.folder.appendingPathComponent("settings.backup.json")
        if files.fileExists(atPath: Paths.settings.path), !files.fileExists(atPath: backup.path) {
            try files.copyItem(at: Paths.settings, to: backup)
        }
        json["statusLine"] = ["type": "command", "command": command]
        try save(json)
    }

    static func disconnect() throws {
        guard isConnected else { return }
        var json = try settings()
        json.removeValue(forKey: "statusLine")
        try save(json)
    }
}

/// Makes Claude Code summarise long chats sooner, so less is re-read on every request.
enum Saver {
    static let key = "CLAUDE_CODE_AUTO_COMPACT_WINDOW", value = "200000"
    static let outputKey = "bashOutputMaxChars", outputValue = 6000

    static var isOn: Bool {
        guard let json = try? Connection.settings() else { return false }
        return (json["env"] as? [String: Any])?[key] as? String == value && json[outputKey] != nil
    }

    static func set(_ on: Bool) throws {
        var json = try Connection.settings()
        if json["env"] != nil, !(json["env"] is [String: Any]) {
            throw Connection.Problem(errorDescription: "The env setting isn't in the expected form, so nothing was changed.")
        }
        var env = json["env"] as? [String: Any] ?? [:]
        if let other = env[key] as? String, other != value {
            throw Connection.Problem(errorDescription: "You already set a compact window of \(other). It was left as it is.")
        }
        if on { env[key] = value } else { env.removeValue(forKey: key) }
        if env.isEmpty { json.removeValue(forKey: "env") } else { json["env"] = env }
        // A limit the person chose themselves is never overwritten or removed.
        if on, json[outputKey] == nil { json[outputKey] = outputValue }
        if !on, json[outputKey] as? Int == outputValue { json.removeValue(forKey: outputKey) }
        let files = FileManager.default
        try files.createDirectory(at: Paths.folder, withIntermediateDirectories: true)
        let backup = Paths.folder.appendingPathComponent("settings.before-saver.json")
        if on, !isOn, files.fileExists(atPath: Paths.settings.path) {
            try? files.removeItem(at: backup)
            try files.copyItem(at: Paths.settings, to: backup)
        }
        try Connection.save(json)
    }
}

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case icon = "Icon only", session = "Session percentage", weekly = "Weekly percentage"
    var id: String { rawValue }
}

enum Look: String, CaseIterable, Identifiable {
    case system = "System", light = "Light", dark = "Dark"
    var id: String { rawValue }
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum Pane: String, CaseIterable, Identifiable {
    case overview = "Overview", history = "Usage history", preferences = "Preferences"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "gauge.medium"
        case .history: "chart.bar"
        case .preferences: "gearshape"
        }
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var usage = Usage()
    @Published var updated: Date?
    @Published var loading = false
    @Published var connected = Connection.isConnected
    @Published var saving = Saver.isOn
    @Published var saverError: String?
    @Published var connectionError: String?
    @Published var notificationError: String?
    @Published var confirming = false
    @Published var pane = Pane.overview
    @Published var justRefreshed = false
    @Published var look = Look(rawValue: UserDefaults.standard.string(forKey: "look") ?? "") ?? .light {
        didSet { UserDefaults.standard.set(look.rawValue, forKey: "look"); NSApp.appearance = look.appearance }
    }

    @Published var interval = UserDefaults.standard.object(forKey: "interval") as? Int ?? 60 {
        didSet { UserDefaults.standard.set(interval, forKey: "interval"); schedule() }
    }
    @Published var style = MenuBarStyle(rawValue: UserDefaults.standard.string(forKey: "style") ?? "") ?? .session {
        didSet { UserDefaults.standard.set(style.rawValue, forKey: "style") }
    }
    @Published var notify = UserDefaults.standard.bool(forKey: "notify") {
        didSet { UserDefaults.standard.set(notify, forKey: "notify"); if notify { askPermission() } }
    }
    @Published var threshold = UserDefaults.standard.object(forKey: "threshold") as? Int ?? 80 {
        didSet { UserDefaults.standard.set(threshold, forKey: "threshold") }
    }

    private var timer: Timer?

    func start() {
        NSApp.appearance = look.appearance
        refresh()
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(interval), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// The spinner stays up briefly so a fast refresh is still visible.
    func refresh() {
        guard !loading else { return }
        loading = true
        justRefreshed = false
        Task {
            async let pause: Void? = try? Task.sleep(for: .milliseconds(450))
            let result = await Task.detached(priority: .userInitiated) { Reader.read() }.value
            _ = await pause
            usage = result
            updated = Date()
            loading = false
            justRefreshed = true
            connected = Connection.isConnected
            alertIfNeeded()
            try? await Task.sleep(for: .seconds(2))
            justRefreshed = false
        }
    }

    func setConnected(_ on: Bool) {
        do {
            if on { try Connection.connect() } else { try Connection.disconnect() }
            connectionError = nil
        } catch {
            connectionError = error.localizedDescription
        }
        connected = Connection.isConnected
        refresh()
    }

    func setSaving(_ on: Bool) {
        do { try Saver.set(on); saverError = nil } catch { saverError = error.localizedDescription }
        saving = Saver.isOn
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                connectionError = "Couldn't change the login item: \(error.localizedDescription)"
            }
            objectWillChange.send()
        }
    }

    private func askPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in
                self.notificationError = granted ? nil : "Notifications are off for this app in System Settings."
            }
        }
    }

    /// One notification per window: the reset time identifies the window.
    private func alertIfNeeded() {
        guard notify else { return }
        for (name, window) in [("Session", usage.session), ("Weekly", usage.weekly)] {
            guard let window, window.percent >= Double(threshold) else { continue }
            let key = "alerted.\(name)"
            guard UserDefaults.standard.double(forKey: key) != window.resets.timeIntervalSince1970 else { continue }
            UserDefaults.standard.set(window.resets.timeIntervalSince1970, forKey: key)
            let content = UNMutableNotificationContent()
            content.title = "\(name) usage at \(Int(window.percent))%"
            content.body = "Resets \(window.resets.formatted(date: .abbreviated, time: .shortened))."
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
        }
    }
}
