import BerthCore
import SwiftUI

@main
struct BerthApp: App {
    @State private var model = AppModel.live()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .commands {
            BerthCommands()
        }
    }
}

private struct WindowBridgeKey: FocusedValueKey {
    typealias Value = WindowBridge
}

struct WindowBridge {
    var newHost: () -> Void
    var showSettings: () -> Void
    var reconnect: () -> Void
    var disconnect: () -> Void
    var clearScrollback: () -> Void
    var canReconnect: Bool
    var canDisconnect: Bool
}

extension FocusedValues {
    var windowBridge: WindowBridge? {
        get { self[WindowBridgeKey.self] }
        set { self[WindowBridgeKey.self] = newValue }
    }
}

struct BerthCommands: Commands {
    @FocusedValue(\.windowBridge) private var bridge

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Host") { bridge?.newHost() }
                .keyboardShortcut("n", modifiers: .command)
        }
        CommandMenu("Session") {
            Button("Reconnect") { bridge?.reconnect() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(bridge?.canReconnect != true)
            Button("Disconnect") { bridge?.disconnect() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(bridge?.canDisconnect != true)
            Divider()
            Button("Clear Scrollback") { bridge?.clearScrollback() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
        }
        CommandGroup(after: .sidebar) {
            Button("Settings") { bridge?.showSettings() }
                .keyboardShortcut(",", modifiers: .command)
        }
    }
}
