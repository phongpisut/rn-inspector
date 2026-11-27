import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct RNInspectorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = InspectorStore()
    @State private var agent = ClaudeAgent()

    var body: some Scene {
        WindowGroup("RN Inspector") {
            ContentView()
                .environment(store)
                .environment(agent)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1080, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1480, height: 920)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Clear Captured Data") { store.clear() }
                    .keyboardShortcut("k", modifiers: .command)
                Button("Export Capture…") { store.exportJSONL() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
                .environment(store)
                .environment(agent)
                .preferredColorScheme(.dark)
        }
    }
}
