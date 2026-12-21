import BerthCore
import SwiftUI
import UIKit

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    @State private var selection: UUID?
    @State private var session: SessionModel?
    @State private var editor: EditorRoute?
    @State private var showSettings = false

    var body: some View {
        NavigationSplitView {
            HostListView(
                selection: $selection,
                activeSession: session,
                onNew: { editor = .newHost },
                onEdit: { editor = .edit($0) },
                onSettings: { showSettings = true }
            )
            .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 460)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(item: $editor) { route in
            HostEditorView(existing: route.profile)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .task { await app.bootstrap() }
        .onChange(of: selection) { _, id in
            guard let id else { return }
            guard let profile = app.hosts.first(where: { $0.id == id }) else { return }
            open(profile)
        }
        .onChange(of: app.hosts) { _, hosts in
            let ids = hosts.map(\.id)
            if let session, let updated = hosts.first(where: { $0.id == session.profile.id }) {
                session.updateProfile(updated)
            }
            guard let session, !ids.contains(session.profile.id) else { return }
            session.shutdown()
            self.session = nil
            if let selection, !ids.contains(selection) {
                self.selection = nil
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                session?.sceneBecameActive()
            case .background:
                holdConnectionBriefly()
            default:
                break
            }
        }
        .focusedSceneValue(\.windowBridge, bridge)
    }

    @ViewBuilder
    private var detail: some View {
        if let loadError = app.loadError, !app.isReady {
            ContentUnavailableView(
                "Berth couldn't start",
                systemImage: "exclamationmark.triangle",
                description: Text(loadError)
            )
        } else if let session {
            TerminalScreen(session: session) {
                editor = .edit(session.profile)
            }
        } else {
            WelcomeView { editor = .newHost }
        }
    }

    private var bridge: WindowBridge {
        WindowBridge(
            newHost: { editor = .newHost },
            showSettings: { showSettings = true },
            reconnect: { session?.reconnect() },
            disconnect: { session?.disconnect() },
            clearScrollback: { session?.clearScrollback() },
            canReconnect: session?.canReconnect == true,
            canDisconnect: session?.canDisconnect == true
        )
    }

    private func open(_ profile: HostProfile) {
        if let session, session.profile.id == profile.id {
            switch session.phase {
            case .idle, .failed:
                session.connect()
            case .connecting, .awaitingHostTrust, .connected, .disconnecting:
                session.focusTerminal()
            }
            return
        }
        session?.shutdown()
        guard let created = app.makeSession(for: profile) else { return }
        session = created
        created.connect()
    }

    private func holdConnectionBriefly() {
        let identifier = UIApplication.shared.beginBackgroundTask(withName: "Berth SSH") {}
        Task {
            try? await Task.sleep(for: .seconds(2))
            if identifier != .invalid {
                UIApplication.shared.endBackgroundTask(identifier)
            }
        }
    }
}

struct EditorRoute: Identifiable {
    var id: String
    var profile: HostProfile?

    static var newHost: EditorRoute {
        EditorRoute(id: "new-\(UUID().uuidString)", profile: nil)
    }

    static func edit(_ profile: HostProfile) -> EditorRoute {
        EditorRoute(id: profile.id.uuidString, profile: profile)
    }
}
