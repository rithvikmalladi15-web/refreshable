// Opens Refreshable when the Claude app opens and quits it when Claude quits.
// macOS runs this small program in the background while you're connected.
import AppKit

let claude = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "com.anthropic.claudefordesktop"
let ours = "local.refreshable.app"
let workspace = NSWorkspace.shared

/// Asks the process list, because NSRunningApplication's answer can be out of date here.
@discardableResult
func process(_ tool: String) -> Bool {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/" + tool)
    task.arguments = ["-x", "-U", String(getuid()), "Refreshable"]
    task.standardOutput = FileHandle.nullDevice
    guard (try? task.run()) != nil else { return false }
    task.waitUntilExit()
    return task.terminationStatus == 0
}

func openOurs() {
    let installed = ["/Applications", NSHomeDirectory() + "/Applications"].map { $0 + "/Refreshable.app" }
        .first { FileManager.default.fileExists(atPath: $0) }
    guard !process("pgrep"),
          let url = installed.map({ URL(fileURLWithPath: $0) }) ?? workspace.urlForApplication(withBundleIdentifier: ours) else { return }
    let quietly = NSWorkspace.OpenConfiguration()
    quietly.activates = false
    workspace.openApplication(at: url, configuration: quietly)
}

func watch(_ name: NSNotification.Name, _ act: @escaping () -> Void) {
    _ = workspace.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { note in
        if (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == claude { act() }
    }
}

watch(NSWorkspace.didLaunchApplicationNotification, openOurs)
watch(NSWorkspace.didTerminateApplicationNotification) { process("pkill") }
if !NSRunningApplication.runningApplications(withBundleIdentifier: claude).isEmpty { openOurs() }
// A full (but invisible) app loop, so macOS reliably reports launches and quits.
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
