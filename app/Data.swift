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
    var toolCalls = 0
    var repeats = 0
    var saveSince: Date?
    var beforeSave = Reread()
    var sinceSave = Reread()
    var logProblem: String?
    var limitsProblem: String?
    var limitsSaved: Date?
    var lastSeen: Date?
    var plan: String?
    /// Tokens in the most recent chat: all of it is sent again with the next message.
    var chatSize: Double = 0
    /// Of everything sent in the last 30 days, the part Claude already had cached.
    var cached: Double?
}

/// Chat re-read from cache, so two periods can be compared per request.
struct Reread: Equatable {
    var tokens: Double = 0
    var requests = 0
    var average: Double { requests > 0 ? tokens / Double(requests) : 0 }
}

/// A read or search, with whether it repeated an identical one that nothing had changed since.
struct ToolCall {
    var id: String
    var time: Date
    var repeated: Bool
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
        usage.lastSeen = Connection.lastSeen
        readLimits(into: &usage, now: now)
        readLogs(into: &usage, now: now)
        readPlan(into: &usage, now: now)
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
        var reread: Double
        var context: Double
    }

    /// Unchanged log files are not parsed twice. Only one refresh runs at a time.
    private nonisolated(unsafe) static var cache: [String: (stamp: Date, records: [Record], calls: [ToolCall])] = [:]

    /// What a cache read costs relative to new input, at published API prices (December 2026).
    private static func readRate(_ model: String) -> Double {
        let name = model.replacingOccurrences(of: "claude-", with: "")
        if ["fable-5-1", "fable-5-2"].contains(where: name.hasPrefix) { return 0.025 }
        if ["opus-5-5", "opus-5-6", "sonnet-5-5", "sonnet-5-6"].contains(where: name.hasPrefix) { return 0.05 }
        return 0.1
    }

    private static func parse(_ text: String) -> ([Record], [ToolCall]) {
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var records: [Record] = [], calls: [ToolCall] = []
        var asked = Set<String>(), ids = Set<String>()
        for line in text.split(separator: "\n") where line.contains("\"usage\"") || line.contains("\"isCompactSummary\"") {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            // After a summary, reading something again is needed.
            if entry["isCompactSummary"] as? Bool == true { asked.removeAll() }
            if let message = entry["message"] as? [String: Any], let blocks = message["content"] as? [[String: Any]],
               let time = (entry["timestamp"] as? String).flatMap(stamp.date(from:)) {
                for block in blocks where block["type"] as? String == "tool_use" {
                    guard let id = block["id"] as? String, ids.insert(id).inserted,
                          let name = block["name"] as? String else { continue }
                    var repeated = false
                    if ["Read", "Grep", "Glob"].contains(name) {
                        let input = (try? JSONSerialization.data(withJSONObject: block["input"] ?? [:], options: .sortedKeys)) ?? Data()
                        repeated = !asked.insert(name + String(decoding: input, as: UTF8.self)).inserted
                    } else if ["Edit", "Write", "Bash", "NotebookEdit"].contains(name) {
                        asked.removeAll()
                    }
                    calls.append(ToolCall(id: id, time: time, repeated: repeated))
                }
            }
            guard let message = entry["message"] as? [String: Any],
                  let counts = message["usage"] as? [String: Any],
                  let id = message["id"] as? String,
                  message["model"] as? String != "<synthetic>",
                  let time = (entry["timestamp"] as? String).flatMap(stamp.date(from:)) else { continue }
            func n(_ k: String) -> Double { counts[k] as? Double ?? 0 }
            let hour = (counts["cache_creation"] as? [String: Any])?["ephemeral_1h_input_tokens"] as? Double ?? 0
            let weight = n("input_tokens") + (n("cache_creation_input_tokens") - hour) * 1.25 + hour * 2
                + n("cache_read_input_tokens") * readRate(message["model"] as? String ?? "") + n("output_tokens") * 5
            records.append(Record(id: id, time: time, weight: weight, model: message["model"] as? String ?? "unknown", reread: n("cache_read_input_tokens"),
                                  context: n("cache_read_input_tokens") + n("cache_creation_input_tokens") + n("input_tokens")))
        }
        return (records, calls)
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
        var reread = 0.0, sent = 0.0
        var seen = Set<String>(), byDay: [Date: LocalTotals] = [:], byModel: [String: Double] = [:], unreadable = 0
        // The settings backup is written at the moment save mode is turned on.
        if Saver.isOn {
            let backup = Paths.folder.appendingPathComponent("settings.before-saver.json")
            usage.saveSince = try? backup.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate
        }
        var seenCalls = Set<String>()
        var latest = Date.distantPast
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            let changed = (try? url.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            guard changed > start else { continue }
            if cache[url.path]?.stamp != changed {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { unreadable += 1; continue }
                let parsed = parse(text)
                cache[url.path] = (changed, parsed.0, parsed.1)
            }
            for call in cache[url.path]?.calls ?? [] where call.time >= start && seenCalls.insert(call.id).inserted {
                usage.toolCalls += 1
                if call.repeated { usage.repeats += 1 }
            }
            if !url.path.contains("/subagents/"), let last = cache[url.path]?.records.last, last.time > latest {
                latest = last.time
                usage.chatSize = last.context
            }
            // Only chats started after the switch use the new settings.
            let began = cache[url.path]?.records.first?.time ?? .distantPast
            for record in cache[url.path]?.records ?? [] where record.time >= start && seen.insert(record.id).inserted {
                let day = calendar.startOfDay(for: record.time)
                byDay[day, default: LocalTotals()].tokens += record.weight
                byDay[day, default: LocalTotals()].requests += 1
                usage.month.tokens += record.weight
                usage.month.requests += 1
                if let since = usage.saveSince {
                    if record.time < since {
                        usage.beforeSave.tokens += record.weight
                        usage.beforeSave.requests += 1
                    } else if began >= since {
                        usage.sinceSave.tokens += record.weight
                        usage.sinceSave.requests += 1
                    }
                }
                byModel[record.model, default: 0] += record.weight
                reread += record.reread
                sent += record.context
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
        if sent > 0 { usage.cached = reread / sent }
        if unreadable > 0 { usage.logProblem = "\(unreadable) log files couldn't be read, so totals may be low." }
        if !byDay.isEmpty {
            usage.days = (0..<30).map {
                let date = calendar.date(byAdding: .day, value: $0, to: start)!
                return Day(date: date, totals: byDay[date] ?? LocalTotals())
            }
        }
    }
}

/// Links Claude Code to this app: a status line and two hooks that run one small script.
/// "Connected" is only claimed once Claude Code has actually run it.
enum Connection {
    struct Problem: LocalizedError {
        var errorDescription: String?
    }

    static let events = ["SessionStart", "UserPromptSubmit"]
    static var command: String { "\"\(Paths.script.path)\"" }
    static var seenFile: URL { Paths.folder.appendingPathComponent("seen") }

    /// When Claude Code last ran the script, or nil if it never has.
    static var lastSeen: Date? {
        (try? FileManager.default.attributesOfItem(atPath: seenFile.path))?[.modificationDate] as? Date
    }

    private static func ownsStatusLine(_ json: [String: Any]) -> Bool {
        (json["statusLine"] as? [String: Any])?["command"] as? String == command
    }

    private static func isOurs(_ entry: Any) -> Bool {
        ((entry as? [String: Any])?["hooks"] as? [[String: Any]])?
            .contains { ($0["command"] as? String)?.hasPrefix(command) == true } == true
    }

    /// The settings are in place. This alone does not prove Claude Code uses them.
    static var isConnected: Bool {
        guard let json = try? settings(), let hooks = json["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { (hooks[$0] as? [Any])?.contains(where: isOurs) == true }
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

    static func writeScript() throws {
        // Records that Claude Code ran it. As a status line it also keeps the rate_limits object.
        let script = """
        #!/bin/sh
        dir="$(dirname "$0")"
        touch "$dir/seen"
        case "$1" in
          start)
            # Open the app, in the background, unless it's already running.
            pgrep -xq Refreshable || open -g -b local.refreshable.app >/dev/null 2>&1
            echo '{"systemMessage":"Refreshable is connected."}' ;;
          prompt) ;;
          *)
            /usr/bin/plutil -extract rate_limits json -o "$dir/limits.tmp" - >/dev/null 2>&1 && mv "$dir/limits.tmp" "$dir/limits.json"
            if grep -Eq '"CLAUDE_CODE_AUTO_COMPACT_WINDOW" *: *"(100|200)000"' "$dir/../settings.json" 2>/dev/null; then
              echo "Refreshable connected · save mode on"
            else
              echo "Refreshable connected"
            fi ;;
        esac
        exit 0
        """
        try FileManager.default.createDirectory(at: Paths.folder, withIntermediateDirectories: true)
        try script.write(to: Paths.script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Paths.script.path)
    }

    static func connect() throws {
        var json = try settings()
        if json["hooks"] != nil, !(json["hooks"] is [String: Any]) {
            throw Problem(errorDescription: "The hooks setting isn't in the expected form, so nothing was changed.")
        }
        try writeScript()
        let backup = Paths.folder.appendingPathComponent("settings.backup.json")
        if FileManager.default.fileExists(atPath: Paths.settings.path), !FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.copyItem(at: Paths.settings, to: backup)
        }
        var hooks = json["hooks"] as? [String: Any] ?? [:]
        for (event, word) in zip(events, ["start", "prompt"]) {
            var list = (hooks[event] as? [Any] ?? []).filter { !isOurs($0) }
            list.append(["hooks": [["type": "command", "command": "\(command) \(word)"]]])
            hooks[event] = list
        }
        json["hooks"] = hooks
        Follow.install()
        // Someone's own status line is left alone; the hooks still connect.
        if json["statusLine"] == nil { json["statusLine"] = ["type": "command", "command": command] }
        try save(json)
    }

    static func disconnect() throws {
        var json = try settings()
        if ownsStatusLine(json) { json.removeValue(forKey: "statusLine") }
        if var hooks = json["hooks"] as? [String: Any] {
            for event in events {
                guard let list = hooks[event] as? [Any] else { continue }
                let rest = list.filter { !isOurs($0) }
                if rest.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = rest }
            }
            if hooks.isEmpty { json.removeValue(forKey: "hooks") } else { json["hooks"] = hooks }
        }
        Follow.remove()
        try? FileManager.default.removeItem(at: seenFile)
        try save(json)
    }
}

/// A login item that opens and quits this app along with the Claude app (follow.swift).
enum Follow {
    private static let label = "local.refreshable.follow"
    private static var helper: URL { Paths.folder.appendingPathComponent("follow") }
    private static var plist: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static func install() {
        let files = FileManager.default
        // The helper is copied out, so it keeps working if the app is moved.
        guard let bundled = Bundle.main.url(forResource: "follow", withExtension: nil),
              let data = try? PropertyListSerialization.data(fromPropertyList: [
                  "Label": label, "ProgramArguments": [helper.path], "RunAtLoad": true, "KeepAlive": true,
              ] as [String: Any], format: .xml, options: 0) else { return }
        if files.contentsEqual(atPath: bundled.path, andPath: helper.path), (try? Data(contentsOf: plist)) == data { return }
        launchctl("bootout", "gui/\(getuid())/\(label)")
        try? files.removeItem(at: helper)
        try? files.copyItem(at: bundled, to: helper)
        try? files.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: plist, options: .atomic)
        launchctl("bootstrap", "gui/\(getuid())", plist.path)
    }

    static func remove() {
        launchctl("bootout", "gui/\(getuid())/\(label)")
        try? FileManager.default.removeItem(at: plist)
        try? FileManager.default.removeItem(at: helper)
    }

    private static func launchctl(_ arguments: String...) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }
}

/// How hard to save. Standard only keeps chats shorter. Max also picks a cheaper model and less effort.
enum SaveLevel: String, CaseIterable, Identifiable {
    case off = "Off", standard = "Standard", max = "Max"
    var id: String { rawValue }
    var window: String? { self == .off ? nil : self == .max ? "100000" : "200000" }
    var output: Int? { self == .off ? nil : self == .max ? 4000 : 6000 }
    var summary: String {
        switch self {
        case .off: "Claude Code's usual settings."
        case .standard: "Shorter chats and shorter command output."
        case .max: "Also Sonnet at medium effort. Answers can be weaker, and it isn't shown to save more."
        }
    }
}

/// Makes Claude Code re-read less, by changing its settings for new chats.
enum Saver {
    static let key = "CLAUDE_CODE_AUTO_COMPACT_WINDOW", effortKey = "CLAUDE_CODE_EFFORT_LEVEL"
    static let outputKey = "bashOutputMaxChars"
    private static var maxFile: URL { Paths.folder.appendingPathComponent("max.json") }

    static var level: SaveLevel {
        guard let json = try? Connection.settings(), json[outputKey] != nil,
              let window = (json["env"] as? [String: Any])?[key] as? String else { return .off }
        return SaveLevel.allCases.first { $0.window == window } ?? .off
    }
    static var isOn: Bool { level != .off }

    static func set(_ level: SaveLevel) throws {
        var json = try Connection.settings()
        if json["env"] != nil, !(json["env"] is [String: Any]) {
            throw Connection.Problem(errorDescription: "The env setting isn't in the expected form, so nothing was changed.")
        }
        var env = json["env"] as? [String: Any] ?? [:]
        let ours = SaveLevel.allCases.compactMap(\.window)
        if let other = env[key] as? String, !ours.contains(other) {
            throw Connection.Problem(errorDescription: "You already set a compact window of \(other). It was left as it is.")
        }
        let wasOn = isOn, files = FileManager.default
        try files.createDirectory(at: Paths.folder, withIntermediateDirectories: true)
        if let window = level.window { env[key] = window } else { env.removeValue(forKey: key) }
        // A limit the person chose themselves is never overwritten or removed.
        let limit = json[outputKey] as? Int
        if json[outputKey] == nil || SaveLevel.allCases.compactMap(\.output).contains(limit ?? -1) {
            if let output = level.output { json[outputKey] = output } else { json.removeValue(forKey: outputKey) }
        }
        // Max changes the model and effort, remembering what was there so leaving it puts that back.
        let remembered = (try? Data(contentsOf: maxFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
        if level == .max, remembered == nil {
            var old: [String: String] = [:]
            old["model"] = json["model"] as? String
            old["effort"] = env[effortKey] as? String
            try JSONSerialization.data(withJSONObject: old).write(to: maxFile, options: .atomic)
            json["model"] = "sonnet"
            env[effortKey] = "medium"
        } else if level != .max, let old = remembered {
            // Anything changed by hand since is left alone.
            if json["model"] as? String == "sonnet" { json["model"] = old["model"] }
            if env[effortKey] as? String == "medium" { env[effortKey] = old["effort"] }
        }
        if env.isEmpty { json.removeValue(forKey: "env") } else { json["env"] = env }
        let backup = Paths.folder.appendingPathComponent("settings.before-saver.json")
        if level != .off, !wasOn, files.fileExists(atPath: Paths.settings.path) {
            try? files.removeItem(at: backup)
            try files.copyItem(at: Paths.settings, to: backup)
        }
        try Connection.save(json)
        if level != .max { try? files.removeItem(at: maxFile) }
        // Keeps the Terminal status line in step with the level.
        if Connection.isConnected { try Connection.writeScript() }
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
    @Published var level = Saver.level
    @Published var saverError: String?
    @Published var connectionError: String?
    @Published var notificationError: String?
    @Published var confirming = false
    @Published var pane = Pane.overview
    @Published var justRefreshed = false
    @Published var look = Look(rawValue: UserDefaults.standard.string(forKey: "look") ?? "") ?? .dark {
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
        // A connection made by an older version gets the current script.
        if Connection.isConnected {
            try? Connection.writeScript()
            Follow.install()
        }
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

    func setLevel(_ new: SaveLevel) {
        do { try Saver.set(new); saverError = nil } catch { saverError = error.localizedDescription }
        level = Saver.level
    }

    /// The one-button start: connect, and turn on standard saving if it's off.
    func connectAndSave() {
        setConnected(true)
        if connectionError == nil, level == .off { setLevel(.standard) }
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
