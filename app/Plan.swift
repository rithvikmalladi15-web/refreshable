import Foundation

/// The plan name and its limits, as Claude Code itself reports them.
extension Reader {
    private nonisolated(unsafe) static var asked: (at: Date, text: String)?
    private static var testing: Bool { ProcessInfo.processInfo.environment["REFRESHABLE_HOME"] != nil }

    static func readPlan(into usage: inout Usage, now: Date) {
        usage.plan = planName()
        guard !testing, let text = usageReport(now: now) else { return }
        // Claude Code's answer wins over the status line's saved copy.
        if let session = window("Current session", in: text, now: now) { usage.session = session }
        if let week = window("Current week (all models)", in: text, now: now) { usage.weekly = week }
    }

    /// Only the plan type is read from this file, never the name or email beside it.
    static func planName() -> String? {
        let folder = testing ? Paths.claude : FileManager.default.homeDirectoryForCurrentUser
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(".claude.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = json["oauthAccount"] as? [String: Any],
              let type = account["organizationType"] as? String else { return nil }
        let tier = account["organizationRateLimitTier"] as? String ?? ""
        switch type {
        case "claude_pro": return "Pro"
        case "claude_max": return tier.contains("20x") ? "Max 20x" : tier.contains("5x") ? "Max 5x" : "Max"
        case "claude_team": return "Team"
        case "claude_enterprise": return "Enterprise"
        default: return nil
        }
    }

    private static func claudeBinary() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var places = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        // The desktop app keeps its own copy, one folder per version.
        let root = "\(home)/Library/Application Support/Claude/claude-code"
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        for version in versions {
            for build in (try? FileManager.default.contentsOfDirectory(atPath: "\(root)/\(version)")) ?? [] {
                places.append("\(root)/\(version)/\(build)/claude.app/Contents/MacOS/claude")
            }
        }
        return places.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs `claude -p /usage`, which uses no tokens. Hooks are off so it can't count as "connected".
    private static func usageReport(now: Date) -> String? {
        if let asked, now.timeIntervalSince(asked.at) < 120 { return asked.text }
        guard let binary = claudeBinary() else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["-p", "/usage", "--settings", "{\"disableAllHooks\":true}",
                             "--no-session-persistence", "--strict-mcp-config"]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { if process.isRunning { process.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        asked = (now, text)
        return text
    }

    /// Reads "Current session: 5% used · … · resets Dec 23 at 2am (America/Los_Angeles)".
    static func window(_ name: String, in text: String, now: Date) -> LimitWindow? {
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix(name + ":") }),
              let used = line.firstMatch(of: #/(\d+(?:\.\d+)?)% used/#), let percent = Double(used.1),
              let reset = line.firstMatch(of: #/resets (.+?) \(([^)]+)\)/#),
              let zone = TimeZone(identifier: String(reset.2)) else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        // Midnight, so "10pm" doesn't pick up the current minutes.
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        format.defaultDate = local.startOfDay(for: now)
        for pattern in ["MMM d 'at' h:mma", "MMM d 'at' ha", "h:mma", "ha"] {
            format.dateFormat = pattern
            guard var date = format.date(from: String(reset.1)) else { continue }
            // No year or day is given, so take the next time it can mean.
            if date < now {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = zone
                date = calendar.date(byAdding: pattern.hasPrefix("MMM") ? .year : .day, value: 1, to: date) ?? date
            }
            return LimitWindow(percent: min(max(percent, 0), 100), resets: date)
        }
        return nil
    }
}

/// How long the rest of a limit lasts if use carries on at this window's average rate.
/// Anthropic's 2026 holiday offer: usage counts half toward plan limits.
/// Dates from support.claude.com/en/articles/19096155
enum Holiday {
    static let start = date("2026-12-21T11:00:00-08:00")
    static let end = date("2027-01-03T16:00:00-08:00")
    static let resetBy = date("2026-12-24T23:59:00-08:00")
    private static func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    /// Only for plans the offer names, and only while it runs.
    static func text(plan: String?, now: Date) -> String? {
        guard let plan, plan != "Enterprise", now >= start, now < end else { return nil }
        let day = Date.FormatStyle.dateTime.month().day()
        var text = "Holiday 2x is on until \(end.formatted(day)): usage counts half. Claude applies it, so these percentages need no adjusting."
        if now < resetBy { text += " Check claude.ai Settings > Usage for a free limit reset, good until \(resetBy.formatted(day))." }
        return text
    }
}

func paceText(_ window: LimitWindow, length: TimeInterval, now: Date) -> String {
    if window.percent >= 100 { return "Used up until the reset" }
    let toReset = window.resets.timeIntervalSince(now), passed = length - toReset
    // A few minutes of use says nothing about the rest of the window.
    guard passed >= length / 20, window.percent >= 3 else { return "Too early to tell your pace" }
    let left = (100 - window.percent) / (window.percent / passed)
    if left >= toReset { return "At this pace it lasts until the reset" }
    let minutes = Int(left / 60)
    let span = minutes >= 2880 ? "\(minutes / 1440) days" : minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"
    return "At this pace, runs out in about \(span)"
}
