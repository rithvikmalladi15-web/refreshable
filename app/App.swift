import AppKit
import SwiftUI

@main
struct Main {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--saver"), args.count > i + 1 {
            do { try Saver.set(args[i + 1] == "max" ? .max : args[i + 1] == "on" ? .standard : .off); print(Saver.level.rawValue.lowercased()) }
            catch { print(error.localizedDescription); exit(1) }
        } else if let i = args.firstIndex(of: "--connect"), args.count > i + 1 {
            do {
                if args[i + 1] == "on" { try Connection.connect() } else { try Connection.disconnect() }
                print(Connection.isConnected ? "on" : "off")
            } catch { print(error.localizedDescription); exit(1) }
        } else if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 {
            MainActor.assumeIsolated { Snapshot.run(to: URL(fileURLWithPath: args[i + 1])) }
        } else {
            UsageApp.main()
        }
    }
}

struct UsageApp: App {
    @StateObject private var store: Store

    init() {
        let store = Store()
        _store = StateObject(wrappedValue: store)
        Task { @MainActor in store.start() }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(store: store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Window("Refreshable", id: "main") { MainView(store: store) }
            .defaultSize(width: 760, height: 540)
            .windowResizability(.contentMinSize)
    }
}

struct MenuBarLabel: View {
    @ObservedObject var store: Store

    private var percent: Double? {
        switch store.style {
        case .icon: nil
        case .session: store.usage.session?.percent
        case .weekly: store.usage.weekly?.percent
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.2.circlepath")
            if let percent { Text("\(Int(percent.rounded()))%").monospacedDigit() }
        }
        .accessibilityLabel("Refreshable")
    }
}

/// Draws the real views to PNG files so they can be checked: `--snapshot <folder>`.
@MainActor
enum Snapshot {
    static func run(to folder: URL) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let store = Store()
        store.usage = Reader.read()
        store.updated = Date()
        store.connected = Connection.isConnected
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            save(PanelView(store: store), appearance, folder.appendingPathComponent("panel-\(name).png"))
            for pane in Pane.allCases {
                store.pane = pane
                save(MainView(store: store).frame(width: 760, height: 620), appearance,
                     folder.appendingPathComponent("\(pane)-\(name).png"))
            }
        }
    }

    private static func save(_ view: some View, _ appearance: NSAppearance.Name, _ url: URL) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        window.setContentSize(host.fittingSize)
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: url)
    }
}
