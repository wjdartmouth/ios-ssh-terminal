import BerthCore
import Foundation
import Observation

@MainActor
@Observable
final class SessionModel {
    private(set) var profile: HostProfile
    private let director: SessionDirector
    private let preferences: @MainActor () -> TerminalPreferences
    private let loadProfile: () async -> HostProfile
    private let loadCredential: () async throws -> SavedCredential
    private let onConnected: (Date) async -> Void

    private(set) var phase: SessionPhase = .idle
    private(set) var connectionEpoch = 0
    private(set) var statusText = "Disconnected"
    var columns = 80
    var rows = 24
    var pixelWidth = 0
    var pixelHeight = 0

    private var outputHandler: ((Data) -> Void)?
    private var resetHandler: (() -> Void)?
    private var pending: [Data] = []
    private var sessionOpen = false
    private var needsReset = false
    private var activated = false
    private var tasks: [Task<Void, Never>] = []

    var copySelection: () -> Void = {}
    var pasteClipboard: () -> Void = {}
    var clearScrollback: () -> Void = {}
    var focusTerminal: () -> Void = {}

    init(
        profile: HostProfile,
        director: SessionDirector,
        preferences: @escaping @MainActor () -> TerminalPreferences,
        loadProfile: @escaping () async -> HostProfile,
        loadCredential: @escaping () async throws -> SavedCredential,
        onConnected: @escaping (Date) async -> Void
    ) {
        self.profile = profile
        self.director = director
        self.preferences = preferences
        self.loadProfile = loadProfile
        self.loadCredential = loadCredential
        self.onConnected = onConnected
    }

    var navigationTitle: String {
        if case .connected(let session) = phase, let title = session.remoteTitle, !title.isEmpty {
            return title
        }
        return profile.title
    }

    var canReconnect: Bool {
        switch phase {
        case .connecting, .awaitingHostTrust, .disconnecting:
            return false
        case .idle, .connected, .failed:
            return true
        }
    }

    var canDisconnect: Bool {
        switch phase {
        case .connecting, .awaitingHostTrust, .connected:
            return true
        case .idle, .disconnecting, .failed:
            return false
        }
    }

    var isConnected: Bool {
        if case .connected = phase { return true }
        return false
    }

    func activate() {
        guard !activated else { return }
        activated = true
        let phases = director.phases
        let output = director.output
        tasks.append(Task { @MainActor in
            for await phase in phases {
                self.apply(phase)
            }
        })
        tasks.append(Task { @MainActor in
            for await chunk in output {
                self.deliver(chunk)
            }
        })
    }

    func shutdown() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        activated = false
        Task { await director.disconnect() }
    }

    func updateProfile(_ profile: HostProfile) {
        self.profile = profile
    }

    func connect() {
        activate()
        Task {
            let current = await loadProfile()
            self.profile = current
            do {
                let credential = try await loadCredential()
                var ready = makeRequest()
                ready.profile = current
                ready.credential = credential
                await director.connect(ready)
            } catch let error as CredentialError {
                let detail = error == .missingPassword
                    ? "The password is missing from the Keychain."
                    : "The private key is missing from the Keychain."
                await director.presentFailure(SessionFailureCopy.make(kind: .invalidProfile, detail: detail))
            } catch {
                await director.presentFailure(
                    SessionFailureCopy.make(kind: .unknown, detail: error.localizedDescription)
                )
            }
        }
    }

    func reconnect() {
        guard canReconnect else { return }
        connect()
    }

    func disconnect() {
        Task { await director.disconnect() }
    }

    func acceptHostKey() {
        Task { await director.acceptPresentedHostKey() }
    }

    func rejectHostKey() {
        Task { await director.rejectPresentedHostKey() }
    }

    func send(_ bytes: ArraySlice<UInt8>) {
        let data = Data(bytes)
        Task { await director.write(data) }
    }

    func resize(columns: Int, rows: Int, pixelWidth: Int, pixelHeight: Int) {
        let geometry = TerminalGeometry.clamped(columns: columns, rows: rows)
        self.columns = geometry.columns
        self.rows = geometry.rows
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        Task {
            await director.resize(
                columns: geometry.columns,
                rows: geometry.rows,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight
            )
        }
    }

    func setRemoteTitle(_ title: String) {
        Task { await director.setRemoteTitle(title) }
    }

    func sceneBecameActive() {
        Task { await director.probeNow() }
    }

    func attachTerminal(
        feed: @escaping (Data) -> Void,
        reset: @escaping () -> Void,
        copy: @escaping () -> Void,
        paste: @escaping () -> Void,
        clear: @escaping () -> Void,
        focus: @escaping () -> Void
    ) {
        outputHandler = feed
        resetHandler = reset
        copySelection = copy
        pasteClipboard = paste
        clearScrollback = clear
        focusTerminal = focus
        if needsReset {
            openSessionIfReady()
        } else if sessionOpen {
            flush()
        }
    }

    private func makeRequest() -> SSHConnectRequest {
        let preferences = preferences()
        return SSHConnectRequest(
            profile: profile,
            credential: SavedCredential(),
            columns: columns,
            rows: rows,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            keepAliveSeconds: preferences.keepAliveSeconds
        )
    }

    private func apply(_ phase: SessionPhase) {
        let wasConnected = isConnected
        self.phase = phase
        statusText = Self.describe(phase)
        if wasConnected {
            if case .connected = phase {
                return
            }
            pending.removeAll()
            sessionOpen = false
            needsReset = false
        }
        if case .connected(let session) = phase {
            connectionEpoch += 1
            needsReset = true
            sessionOpen = false
            openSessionIfReady()
            let connectedAt = session.startedAt
            Task { await self.onConnected(connectedAt) }
        }
    }

    private func deliver(_ data: Data) {
        if sessionOpen, let outputHandler {
            outputHandler(data)
        } else {
            pending.append(data)
        }
    }

    private func openSessionIfReady() {
        guard needsReset, let resetHandler, let outputHandler else { return }
        needsReset = false
        resetHandler()
        sessionOpen = true
        flush(using: outputHandler)
    }

    private func flush() {
        guard let outputHandler else { return }
        flush(using: outputHandler)
    }

    private func flush(using outputHandler: (Data) -> Void) {
        let buffered = pending
        pending.removeAll()
        buffered.forEach(outputHandler)
    }

    private static func describe(_ phase: SessionPhase) -> String {
        switch phase {
        case .idle:
            return "Disconnected"
        case .connecting:
            return "Connecting"
        case .awaitingHostTrust:
            return "Verify host"
        case .connected:
            return "Connected"
        case .disconnecting:
            return "Disconnecting"
        case .failed:
            return "Not connected"
        }
    }
}
