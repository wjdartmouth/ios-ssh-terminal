import Foundation

/// Owns one SSH session: trust prompts, terminal I/O, reconnect, and keep-alives.
public actor SessionDirector: HostTrustDeciding {
    public nonisolated let output: AsyncStream<Data>
    public nonisolated let phases: AsyncStream<SessionPhase>

    public private(set) var phase: SessionPhase = .idle

    private let outputContinuation: AsyncStream<Data>.Continuation
    private let phaseContinuation: AsyncStream<SessionPhase>.Continuation
    private let transport: any SSHTransport
    private let knownHosts: KnownHostStore
    private let sleeper: any ClockSleeping
    private let now: @Sendable () -> Date

    private var channel: (any SSHChannel)?
    private var connectionGeneration = 0
    private var pendingTrust: CheckedContinuation<Bool, Never>?
    private var pendingRecord: HostKeyRecord?
    private var pendingWasMismatch = false
    private var readTask: Task<Void, Never>?
    private var keepAliveTask: Task<Void, Never>?
    private var columns = 80
    private var rows = 24
    private var pixelWidth = 0
    private var pixelHeight = 0

    public init(
        transport: any SSHTransport,
        knownHosts: KnownHostStore,
        sleeper: any ClockSleeping = ContinuousSleeper(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let outputPair = AsyncStream<Data>.makeStream()
        let phasePair = AsyncStream<SessionPhase>.makeStream()
        output = outputPair.stream
        outputContinuation = outputPair.continuation
        phases = phasePair.stream
        phaseContinuation = phasePair.continuation
        self.transport = transport
        self.knownHosts = knownHosts
        self.sleeper = sleeper
        self.now = now
    }

    public func connect(_ request: SSHConnectRequest) async {
        switch phase {
        case .connecting, .awaitingHostTrust, .disconnecting:
            return
        case .connected:
            await disconnect()
        case .idle, .failed:
            break
        }

        connectionGeneration += 1
        let generation = connectionGeneration
        let geometry = TerminalGeometry.clamped(columns: request.columns, rows: request.rows)
        columns = geometry.columns
        rows = geometry.rows
        pixelWidth = max(request.pixelWidth, 0)
        pixelHeight = max(request.pixelHeight, 0)
        apply(.connectRequested)

        if let failure = ConnectionPreflight.failure(profile: request.profile, credential: request.credential) {
            guard generation == connectionGeneration else { return }
            apply(.failed(failure))
            return
        }

        var adjusted = request
        adjusted.columns = geometry.columns
        adjusted.rows = geometry.rows

        do {
            let opened = try await transport.connect(adjusted, trust: self)
            guard generation == connectionGeneration else {
                await opened.close()
                return
            }
            channel = opened
            apply(.shellReady(columns: geometry.columns, rows: geometry.rows, at: now()))
            startReadLoop(opened, generation: generation)
            startKeepAlive(opened, seconds: request.keepAliveSeconds, generation: generation)
        } catch let error as SSHTransportError {
            guard generation == connectionGeneration else { return }
            if case .failed = phase { return }
            apply(.failed(error.failure))
        } catch {
            guard generation == connectionGeneration else { return }
            if case .failed = phase { return }
            apply(.failed(SessionFailureCopy.make(kind: .unknown, detail: error.localizedDescription)))
        }
    }

    public func evaluate(_ record: HostKeyRecord) async throws {
        let known = await knownHosts.all()
        let decision = HostTrust.decide(presented: record, known: known)
        switch decision {
        case .trusted:
            return
        case .firstUse, .mismatch:
            pendingRecord = record
            pendingWasMismatch = {
                if case .mismatch = decision { return true }
                return false
            }()
            apply(.hostKeyPresented(PresentedHostKey(record: record, decision: decision)))
            let accepted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                pendingTrust = continuation
            }
            let stored = pendingRecord
            pendingRecord = nil
            guard accepted, let stored else {
                throw SSHTransportError.hostKeyRejected
            }
            if pendingWasMismatch {
                try await knownHosts.trust(stored)
            } else {
                try await knownHosts.trust(stored)
            }
        }
    }

    public func acceptPresentedHostKey() {
        guard case .awaitingHostTrust = phase else { return }
        apply(.hostKeyAccepted)
        resumeTrust(accepted: true)
    }

    public func rejectPresentedHostKey() {
        guard case .awaitingHostTrust = phase else { return }
        apply(.hostKeyRejected)
        resumeTrust(accepted: false)
    }

    public func disconnect() async {
        connectionGeneration += 1
        let generation = connectionGeneration
        resumeTrust(accepted: false)
        switch phase {
        case .idle:
            return
        case .disconnecting:
            break
        default:
            apply(.disconnectRequested)
        }
        keepAliveTask?.cancel()
        keepAliveTask = nil
        let current = channel
        channel = nil
        await current?.close()
        readTask?.cancel()
        readTask = nil
        if connectionGeneration == generation, case .disconnecting = phase {
            apply(.transportClosed)
        }
    }

    public func write(_ data: Data) async {
        guard case .connected = phase, let channel, !data.isEmpty else { return }
        do {
            try await channel.write(data)
        } catch {
            guard case .connected = phase else { return }
            apply(.failed(SSHTransportError.networkLost.failure))
        }
    }

    public func resize(columns: Int, rows: Int, pixelWidth: Int, pixelHeight: Int) async {
        let geometry = TerminalGeometry.clamped(columns: columns, rows: rows)
        self.columns = geometry.columns
        self.rows = geometry.rows
        self.pixelWidth = max(pixelWidth, 0)
        self.pixelHeight = max(pixelHeight, 0)
        guard case .connected = phase, let channel else { return }
        apply(.resize(columns: geometry.columns, rows: geometry.rows))
        do {
            try await channel.resize(
                columns: geometry.columns,
                rows: geometry.rows,
                pixelWidth: self.pixelWidth,
                pixelHeight: self.pixelHeight
            )
        } catch {
            guard case .connected = phase else { return }
            apply(.failed(SSHTransportError.networkLost.failure))
        }
    }

    public func setRemoteTitle(_ title: String) {
        guard case .connected = phase else { return }
        apply(.titleChanged(title))
    }

    public func dismissError() {
        apply(.dismissError)
    }

    /// Called when the app returns to the foreground. A dead socket fails immediately.
    public func probeNow() async {
        guard case .connected = phase, let channel else { return }
        do {
            try await channel.probeKeepAlive()
        } catch {
            guard case .connected = phase else { return }
            apply(.failed(SSHTransportError.networkLost.failure))
            await channel.close()
        }
    }

    private func resumeTrust(accepted: Bool) {
        let pending = pendingTrust
        pendingTrust = nil
        pending?.resume(returning: accepted)
    }

    private func startReadLoop(_ channel: any SSHChannel, generation: Int) {
        readTask?.cancel()
        let continuation = outputContinuation
        readTask = Task {
            do {
                for try await chunk in channel.output {
                    if Task.isCancelled { return }
                    continuation.yield(chunk)
                }
                await self.handleTransportEnd(generation: generation, error: nil)
            } catch {
                await self.handleTransportEnd(generation: generation, error: error)
            }
        }
    }

    private func startKeepAlive(_ channel: any SSHChannel, seconds: Int, generation: Int) {
        keepAliveTask?.cancel()
        guard seconds > 0 else {
            keepAliveTask = nil
            return
        }
        keepAliveTask = Task {
            var failures = 0
            while !Task.isCancelled {
                do {
                    try await self.sleeper.sleep(seconds: Double(seconds))
                } catch {
                    return
                }
                if Task.isCancelled { return }
                let alive = await self.probeKeepAlive(channel, generation: generation)
                if !alive {
                    failures += 1
                    if failures >= 2 {
                        await self.failKeepAlive(generation: generation)
                        return
                    }
                } else {
                    failures = 0
                }
            }
        }
    }

    private func probeKeepAlive(_ channel: any SSHChannel, generation: Int) async -> Bool {
        guard generation == connectionGeneration, case .connected = phase else { return true }
        do {
            try await channel.probeKeepAlive()
            return true
        } catch {
            return false
        }
    }

    private func failKeepAlive(generation: Int) async {
        guard generation == connectionGeneration, case .connected = phase else { return }
        apply(.failed(SessionFailureCopy.make(kind: .keepAliveFailed, detail: nil)))
        let current = channel
        channel = nil
        await current?.close()
    }

    private func handleTransportEnd(generation: Int, error: Error?) {
        guard generation == connectionGeneration else { return }
        switch phase {
        case .disconnecting:
            apply(.transportClosed)
        case .connected, .connecting:
            if error == nil {
                apply(.transportClosed)
            } else {
                apply(.failed(SSHTransportError.networkLost.failure))
            }
        case .idle, .failed, .awaitingHostTrust:
            break
        }
        channel = nil
    }

    private func apply(_ event: SessionEvent) {
        phase = SessionReducer.reduce(phase, event)
        phaseContinuation.yield(phase)
    }
}
