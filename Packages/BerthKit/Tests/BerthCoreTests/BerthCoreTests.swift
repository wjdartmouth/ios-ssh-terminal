import XCTest
@testable import BerthCore

final class BerthCoreTests: XCTestCase {
    func testSHA256KnownAnswers() {
        XCTAssertEqual(
            SHA256Digest.hex(Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            SHA256Digest.hex(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testOpenSSHFingerprintOfEmptyBlob() {
        XCTAssertEqual(
            SSHFingerprint.sha256(ofWireBlob: Data()),
            "SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU"
        )
    }

    func testProfileValidation() {
        let empty = ProfileDraft(hostname: "", port: "", username: "", password: "")
        let fields = Set(ProfileValidator.issues(in: empty).map(\.field))
        XCTAssertTrue(fields.contains(.hostname))
        XCTAssertTrue(fields.contains(.port))
        XCTAssertTrue(fields.contains(.username))
        XCTAssertTrue(fields.contains(.password))

        var urlHost = ProfileDraft(hostname: "ssh://example.com", username: "ada", password: "pw")
        XCTAssertEqual(ProfileValidator.issues(in: urlHost).first?.field, .hostname)

        urlHost.hostname = "example.com"
        urlHost.port = "0"
        XCTAssertEqual(ProfileValidator.issues(in: urlHost).first?.field, .port)

        let good = ProfileDraft(hostname: "10.0.0.8", port: "2222", username: "ada", password: "pw")
        XCTAssertTrue(ProfileValidator.issues(in: good).isEmpty)

        let stored = ProfileDraft(
            hostname: "example.com",
            username: "ada",
            authentication: .password,
            hasStoredPassword: true
        )
        XCTAssertTrue(ProfileValidator.issues(in: stored).isEmpty)

        let encrypted = OpenSSHFixture.pem(cipher: "aes256-ctr", kdf: "bcrypt", keyType: "ssh-ed25519")
        let needsPhrase = ProfileDraft(
            hostname: "example.com",
            username: "ada",
            authentication: .privateKey,
            privateKey: encrypted
        )
        XCTAssertEqual(ProfileValidator.issues(in: needsPhrase).first?.field, .passphrase)

        var unlocked = needsPhrase
        unlocked.passphrase = "secret"
        XCTAssertTrue(ProfileValidator.issues(in: unlocked).isEmpty)

        let ecdsa = OpenSSHFixture.pem(cipher: "none", kdf: "none", keyType: "ecdsa-sha2-nistp256")
        let ecdsaDraft = ProfileDraft(
            hostname: "example.com",
            username: "ada",
            authentication: .privateKey,
            privateKey: ecdsa
        )
        XCTAssertEqual(ProfileValidator.issues(in: ecdsaDraft).first?.field, .privateKey)
    }

    func testOpenSSHInspectorReadsClearHeader() {
        let pem = OpenSSHFixture.pem(cipher: "aes256-ctr", kdf: "bcrypt", keyType: "ssh-rsa")
        guard case .openSSH(let header) = PrivateKeyInspector.inspect(pem) else {
            return XCTFail("expected an OpenSSH header")
        }
        XCTAssertEqual(header.cipher, "aes256-ctr")
        XCTAssertEqual(header.kdf, "bcrypt")
        XCTAssertEqual(header.keyType, "ssh-rsa")
        XCTAssertTrue(header.isEncrypted)
        XCTAssertEqual(header.displayName, "RSA")
    }

    func testInspectorRecognizesOtherEnvelopes() {
        XCTAssertEqual(PrivateKeyInspector.inspect("-----BEGIN PRIVATE KEY-----\nYQ==\n-----END PRIVATE KEY-----"), .pkcs8)
        XCTAssertEqual(PrivateKeyInspector.inspect("-----BEGIN RSA PRIVATE KEY-----\nYQ==\n-----END RSA PRIVATE KEY-----"), .pkcs1RSA)
        XCTAssertEqual(PrivateKeyInspector.inspect("-----BEGIN EC PRIVATE KEY-----\nYQ==\n-----END EC PRIVATE KEY-----"), .sec1EC)
        XCTAssertEqual(PrivateKeyInspector.inspect("-----BEGIN ENCRYPTED PRIVATE KEY-----\nYQ==\n-----END ENCRYPTED PRIVATE KEY-----"), .encryptedPKCS8)
        XCTAssertEqual(PrivateKeyInspector.inspect("not a key"), .unrecognized)
        XCTAssertEqual(PrivateKeyInspector.inspect("-----BEGIN OPENSSH PRIVATE KEY-----\n!!!!\n-----END OPENSSH PRIVATE KEY-----"), .malformedOpenSSH)
    }

    func testSecretsStayOutOfTheProfileFile() async throws {
        let directory = try temporaryDirectory()
        let store = try ProfileStore(fileURL: directory.appendingPathComponent("profiles.json"))
        let secrets = MemorySecretStore()
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let saved = try await store.save(
            draft: ProfileDraft(
                displayName: "Lab",
                hostname: "lab.local",
                username: "ada",
                password: "s3cret-value"
            ),
            existingID: nil,
            secrets: secrets,
            now: stamp
        )
        let raw = try String(contentsOf: store.fileURL, encoding: .utf8)
        XCTAssertFalse(raw.contains("s3cret-value"))
        XCTAssertTrue(raw.contains("lab.local"))
        let loaded = try await store.credential(for: saved, secrets: secrets)
        XCTAssertEqual(loaded.password, "s3cret-value")

        let kept = try await store.save(
            draft: ProfileDraft(
                displayName: "Lab",
                hostname: "lab.local",
                username: "ada",
                hasStoredPassword: true
            ),
            existingID: saved.id,
            secrets: secrets,
            now: stamp.addingTimeInterval(10)
        )
        let keptCredential = try await store.credential(for: kept, secrets: secrets)
        XCTAssertEqual(keptCredential.password, "s3cret-value")

        let copy = try await store.duplicate(id: saved.id, secrets: secrets, now: stamp.addingTimeInterval(20))
        XCTAssertNotEqual(copy.id, saved.id)
        let copyCredential = try await store.credential(for: copy, secrets: secrets)
        XCTAssertEqual(copyCredential.password, "s3cret-value")

        try await store.delete(id: saved.id, secrets: secrets)
        let remaining = await store.all()
        XCTAssertEqual(remaining.map(\.id), [copy.id])
        XCTAssertNil(try secrets.data(for: SecretAccount(profileID: saved.id, kind: .password)))
    }

    func testPrivateKeyRoundTripDoesNotPersistPassphraseInJSON() async throws {
        let directory = try temporaryDirectory()
        let store = try ProfileStore(fileURL: directory.appendingPathComponent("profiles.json"))
        let secrets = MemorySecretStore()
        let pem = OpenSSHFixture.pem(cipher: "aes256-ctr", kdf: "bcrypt", keyType: "ssh-ed25519")
        let saved = try await store.save(
            draft: ProfileDraft(
                hostname: "example.com",
                username: "ada",
                authentication: .privateKey,
                privateKey: pem,
                passphrase: "phrase-value"
            ),
            existingID: nil,
            secrets: secrets
        )
        let raw = try String(contentsOf: store.fileURL, encoding: .utf8)
        XCTAssertFalse(raw.contains("phrase-value"))
        XCTAssertFalse(raw.contains("OPENSSH PRIVATE KEY"))
        let credential = try await store.credential(for: saved, secrets: secrets)
        XCTAssertEqual(credential.passphrase, "phrase-value")
        XCTAssertTrue(credential.privateKeyPEM?.contains("OPENSSH PRIVATE KEY") == true)
    }

    func testHostTrustDecisions() {
        let now = Date(timeIntervalSince1970: 10)
        let presented = sampleKey(blob: "aaa", fingerprint: "SHA256:one", at: now)
        XCTAssertEqual(HostTrust.decide(presented: presented, known: []), .firstUse(presented))

        let stored = sampleKey(blob: "aaa", fingerprint: "SHA256:one", at: now)
        XCTAssertEqual(HostTrust.decide(presented: presented, known: [stored]), .trusted(stored))

        let changed = sampleKey(blob: "bbb", fingerprint: "SHA256:two", at: now)
        XCTAssertEqual(
            HostTrust.decide(presented: changed, known: [stored]),
            .mismatch(stored: stored, presented: changed)
        )

        var otherType = presented
        otherType.keyType = "ssh-rsa"
        XCTAssertEqual(HostTrust.decide(presented: otherType, known: [stored]), .firstUse(otherType))
    }

    func testKnownHostsRoundTrip() async throws {
        let directory = try temporaryDirectory()
        let store = try KnownHostStore(fileURL: directory.appendingPathComponent("known.json"))
        let record = sampleKey(blob: "aaa", fingerprint: "SHA256:one", at: Date(timeIntervalSince1970: 20))
        try await store.trust(record)
        let reopened = try KnownHostStore(fileURL: store.fileURL)
        let all = await reopened.all()
        XCTAssertEqual(all, [record])
        let changed = sampleKey(blob: "bbb", fingerprint: "SHA256:two", at: Date(timeIntervalSince1970: 30))
        try await reopened.trust(changed)
        let replaced = await reopened.all()
        XCTAssertEqual(replaced, [changed])
        try await reopened.remove(id: changed.id)
        let emptied = await reopened.all()
        XCTAssertTrue(emptied.isEmpty)
    }

    func testIdleFailureIsVisible() {
        let failure = SessionFailureCopy.make(kind: .invalidProfile, detail: "The password is missing from the Keychain.")
        let phase = SessionReducer.reduce(.idle, .failed(failure))
        XCTAssertEqual(phase, .failed(failure))
    }

    func testSessionReducerLifecycle() {
        var phase = SessionPhase.idle
        phase = SessionReducer.reduce(phase, .connectRequested)
        XCTAssertEqual(phase, .connecting)

        let record = sampleKey(blob: "aaa", fingerprint: "SHA256:one", at: Date(timeIntervalSince1970: 1))
        let presented = PresentedHostKey(record: record, decision: .firstUse(record))
        phase = SessionReducer.reduce(phase, .hostKeyPresented(presented))
        XCTAssertEqual(phase, .awaitingHostTrust(presented))

        phase = SessionReducer.reduce(phase, .hostKeyAccepted)
        XCTAssertEqual(phase, .connecting)

        let started = Date(timeIntervalSince1970: 50)
        phase = SessionReducer.reduce(phase, .shellReady(columns: 80, rows: 24, at: started))
        XCTAssertEqual(phase, .connected(ConnectedSession(startedAt: started, columns: 80, rows: 24, remoteTitle: nil)))

        phase = SessionReducer.reduce(phase, .resize(columns: 120, rows: 40))
        phase = SessionReducer.reduce(phase, .titleChanged("vim"))
        XCTAssertEqual(
            phase,
            .connected(ConnectedSession(startedAt: started, columns: 120, rows: 40, remoteTitle: "vim"))
        )

        phase = SessionReducer.reduce(phase, .transportClosed)
        XCTAssertEqual(phase, .failed(SessionFailureCopy.make(kind: .remoteClosed, detail: nil)))

        phase = SessionReducer.reduce(phase, .connectRequested)
        XCTAssertEqual(phase, .connecting)
        phase = SessionReducer.reduce(phase, .disconnectRequested)
        XCTAssertEqual(phase, .disconnecting)
        phase = SessionReducer.reduce(phase, .transportClosed)
        XCTAssertEqual(phase, .idle)
    }

    func testRejectingAHostKeyFailsClosed() {
        let record = sampleKey(blob: "aaa", fingerprint: "SHA256:one", at: Date(timeIntervalSince1970: 1))
        var phase = SessionReducer.reduce(.connecting, .hostKeyPresented(PresentedHostKey(record: record, decision: .firstUse(record))))
        phase = SessionReducer.reduce(phase, .hostKeyRejected)
        guard case .failed(let failure) = phase else {
            return XCTFail("expected failure")
        }
        XCTAssertEqual(failure.kind, .hostKeyRejected)
        XCTAssertEqual(failure.recovery, .retry)
    }

    func testTerminalKeypad() {
        XCTAssertEqual(TerminalKeypad.bytes(for: .escape), [0x1b])
        XCTAssertEqual(TerminalKeypad.bytes(for: .tab), [0x09])
        XCTAssertEqual(TerminalKeypad.bytes(for: .control("c")), [0x03])
        XCTAssertEqual(TerminalKeypad.bytes(for: .control("C")), [0x03])
        XCTAssertEqual(TerminalKeypad.bytes(for: .control("d")), [0x04])
        XCTAssertEqual(TerminalKeypad.bytes(for: .arrow(.up, applicationCursor: false)), [0x1b, 0x5b, 0x41])
        XCTAssertEqual(TerminalKeypad.bytes(for: .arrow(.left, applicationCursor: true)), [0x1b, 0x4f, 0x44])
        XCTAssertEqual(TerminalGeometry.clamped(columns: 0, rows: 900), TerminalGeometry(columns: 2, rows: 256))
    }

    func testPreferenceClampingAndContrast() {
        var preferences = TerminalPreferences.default
        preferences.fontSize = 80
        preferences.themeID = "missing"
        preferences.keepAliveSeconds = 10
        preferences.scrollbackLines = 3
        let clamped = preferences.clamped()
        XCTAssertEqual(clamped.fontSize, 24)
        XCTAssertEqual(clamped.themeID, "night")
        XCTAssertEqual(clamped.keepAliveSeconds, 15)
        XCTAssertEqual(clamped.scrollbackLines, 10_000)

        for theme in TerminalTheme.all {
            XCTAssertEqual(theme.ansi.count, 16)
        }
        XCTAssertGreaterThan(RGB.contrast(TerminalTheme.night.foreground, TerminalTheme.night.background), 4.5)
        XCTAssertGreaterThan(RGB.contrast(TerminalTheme.paper.foreground, TerminalTheme.paper.background), 4.5)
        XCTAssertGreaterThan(RGB.contrast(TerminalTheme.harbor.foreground, TerminalTheme.harbor.background), 4.5)
        XCTAssertGreaterThan(RGB.contrast(TerminalTheme.amber.foreground, TerminalTheme.amber.background), 4.5)
        XCTAssertFalse(TerminalPreferences.default.allowRemoteClipboardWrite)
    }

    func testFailureCopyIsRecoverable() {
        let auth = SessionFailureCopy.make(kind: .authenticationFailed, detail: nil)
        XCTAssertEqual(auth.recovery, .editCredentials)
        XCTAssertFalse(auth.title.isEmpty)
        XCTAssertFalse(auth.message.isEmpty)

        let dropped = SessionFailureCopy.make(kind: .networkLost, detail: nil)
        XCTAssertEqual(dropped.recovery, .retry)

        let legacy = SSHTransportError.incompatibleServer("sha1").failure
        XCTAssertEqual(legacy.kind, .incompatibleServer)
        XCTAssertTrue(legacy.message.contains("legacy"))
    }

    func testDirectorConnectsFeedsBytesAndDisconnects() async throws {
        let directory = try temporaryDirectory()
        let hosts = try KnownHostStore(fileURL: directory.appendingPathComponent("known.json"))
        let channel = FakeChannel()
        let transport = ScriptedTransport { _, _ in channel }
        let director = SessionDirector(transport: transport, knownHosts: hosts, sleeper: ImmediateSleeper())
        let phases = PhaseLog()
        let watcher = Task {
            for await phase in director.phases {
                await phases.append(phase)
            }
        }
        await director.connect(sampleRequest(keepAlive: 0))
        let connected = await waitUntil { await phases.containsConnected }
        XCTAssertTrue(connected)
        await channel.push(Data("hi".utf8))
        let output = await nextOutput(from: director, count: 2)
        XCTAssertEqual(output, Data("hi".utf8))
        await director.write(Data("ls\n".utf8))
        let writes = await channel.writes
        XCTAssertEqual(writes, [Data("ls\n".utf8)])
        await director.resize(columns: 100, rows: 30, pixelWidth: 800, pixelHeight: 600)
        let resizes = await channel.resizes
        XCTAssertEqual(resizes.last?.0, 100)
        XCTAssertEqual(resizes.last?.1, 30)
        await director.disconnect()
        let idle = await waitUntil { await director.phase == .idle }
        XCTAssertTrue(idle)
        let didClose = await channel.closed
        XCTAssertTrue(didClose)
        watcher.cancel()
    }

    func testDirectorAsksBeforeTrustingANewHost() async throws {
        let directory = try temporaryDirectory()
        let hosts = try KnownHostStore(fileURL: directory.appendingPathComponent("known.json"))
        let record = sampleKey(blob: "aaa", fingerprint: "SHA256:one", at: Date(timeIntervalSince1970: 5))
        let channel = FakeChannel()
        let transport = ScriptedTransport { _, trust in
            try await trust.evaluate(record)
            return channel
        }
        let director = SessionDirector(transport: transport, knownHosts: hosts, sleeper: ImmediateSleeper())
        let request = sampleRequest(keepAlive: 0)
        let task = Task { await director.connect(request) }
        let prompted = await waitUntil {
            if case .awaitingHostTrust = await director.phase { return true }
            return false
        }
        XCTAssertTrue(prompted)
        await director.rejectPresentedHostKey()
        await task.value
        guard case .failed(let failure) = await director.phase else {
            return XCTFail("expected a rejection failure, got \(await director.phase)")
        }
        XCTAssertEqual(failure.kind, .hostKeyRejected)
        let rejectedHosts = await hosts.all()
        XCTAssertTrue(rejectedHosts.isEmpty)

        let retryRequest = sampleRequest(keepAlive: 0)
        let retry = Task { await director.connect(retryRequest) }
        let promptedAgain = await waitUntil {
            if case .awaitingHostTrust = await director.phase { return true }
            return false
        }
        XCTAssertTrue(promptedAgain)
        await director.acceptPresentedHostKey()
        await retry.value
        guard case .connected = await director.phase else {
            return XCTFail("expected a connection")
        }
        let trustedHosts = await hosts.all()
        XCTAssertEqual(trustedHosts.map(\.publicKeyBlobBase64), ["aaa"])
    }

    func testDirectorSurfacesAuthenticationFailure() async throws {
        let directory = try temporaryDirectory()
        let hosts = try KnownHostStore(fileURL: directory.appendingPathComponent("known.json"))
        let transport = ScriptedTransport { _, _ in
            throw SSHTransportError.authenticationFailed
        }
        let director = SessionDirector(transport: transport, knownHosts: hosts, sleeper: ImmediateSleeper())
        await director.connect(sampleRequest(keepAlive: 0))
        guard case .failed(let failure) = await director.phase else {
            return XCTFail("expected failure")
        }
        XCTAssertEqual(failure.kind, .authenticationFailed)
        XCTAssertEqual(failure.recovery, .editCredentials)
    }

    func testDirectorDeclaresTheSessionDeadAfterMissedKeepAlives() async throws {
        let directory = try temporaryDirectory()
        let hosts = try KnownHostStore(fileURL: directory.appendingPathComponent("known.json"))
        let channel = FakeChannel()
        await channel.failProbes(SSHTransportError.networkLost)
        let transport = ScriptedTransport { _, _ in channel }
        let director = SessionDirector(transport: transport, knownHosts: hosts, sleeper: ImmediateSleeper())
        await director.connect(sampleRequest(keepAlive: 15))
        let failed = await waitUntil {
            if case .failed(let failure) = await director.phase {
                return failure.kind == .keepAliveFailed
            }
            return false
        }
        XCTAssertTrue(failed)
        let probes = await channel.probes
        XCTAssertGreaterThanOrEqual(probes, 2)
    }

    func testPreflightCatchesAMissingPassword() {
        var request = sampleRequest(keepAlive: 0)
        request.credential = SavedCredential()
        let failure = ConnectionPreflight.failure(profile: request.profile, credential: request.credential)
        XCTAssertEqual(failure?.kind, .invalidProfile)
    }

    private func nextOutput(from director: SessionDirector, count: Int) async -> Data {
        var collected = Data()
        for await chunk in director.output {
            collected.append(chunk)
            if collected.count >= count { break }
        }
        return collected
    }

    private func waitUntil(attempts: Int = 100, _ body: () async -> Bool) async -> Bool {
        for _ in 0..<attempts {
            if await body() { return true }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        return false
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("berth-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func sampleRequest(keepAlive: Int) -> SSHConnectRequest {
        let profile = HostProfile(
            id: UUID(),
            displayName: "Lab",
            hostname: "example.com",
            port: 22,
            username: "ada",
            authentication: .password,
            allowLegacyAlgorithms: false,
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1),
            lastConnectedAt: nil
        )
        return SSHConnectRequest(
            profile: profile,
            credential: SavedCredential(password: "pw"),
            columns: 80,
            rows: 24,
            pixelWidth: 0,
            pixelHeight: 0,
            keepAliveSeconds: keepAlive
        )
    }

    private func sampleKey(blob: String, fingerprint: String, at date: Date) -> HostKeyRecord {
        HostKeyRecord(
            hostname: "example.com",
            port: 22,
            keyType: "ssh-ed25519",
            publicKeyBlobBase64: blob,
            fingerprintSHA256: fingerprint,
            trustedAt: date
        )
    }
}

private enum OpenSSHFixture {
    static func pem(cipher: String, kdf: String, keyType: String) -> String {
        var body = Data("openssh-key-v1\u{0}".utf8)
        body.append(sshString(Data(cipher.utf8)))
        body.append(sshString(Data(kdf.utf8)))
        body.append(sshString(Data()))
        body.append(uint32(1))
        var publicKey = sshString(Data(keyType.utf8))
        publicKey.append(sshString(Data(repeating: 7, count: 32)))
        body.append(sshString(publicKey))
        body.append(sshString(Data(repeating: 1, count: 8)))
        let encoded = body.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN OPENSSH PRIVATE KEY-----\n\(encoded)\n-----END OPENSSH PRIVATE KEY-----\n"
    }

    private static func sshString(_ data: Data) -> Data {
        var out = uint32(UInt32(data.count))
        out.append(data)
        return out
    }

    private static func uint32(_ value: UInt32) -> Data {
        Data([
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff),
        ])
    }
}

private struct ImmediateSleeper: ClockSleeping {
    func sleep(seconds: TimeInterval) async throws {
        await Task.yield()
    }
}

private actor PhaseLog {
    private(set) var phases: [SessionPhase] = []
    func append(_ phase: SessionPhase) { phases.append(phase) }
    var containsConnected: Bool {
        phases.contains { if case .connected = $0 { return true }; return false }
    }
}

private final class ScriptedTransport: SSHTransport, @unchecked Sendable {
    let body: @Sendable (SSHConnectRequest, any HostTrustDeciding) async throws -> any SSHChannel

    init(_ body: @escaping @Sendable (SSHConnectRequest, any HostTrustDeciding) async throws -> any SSHChannel) {
        self.body = body
    }

    func connect(_ request: SSHConnectRequest, trust: any HostTrustDeciding) async throws -> any SSHChannel {
        try await body(request, trust)
    }
}

private actor FakeChannel: SSHChannel {
    nonisolated let output: AsyncThrowingStream<Data, Error>
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private(set) var writes: [Data] = []
    private(set) var resizes: [(Int, Int)] = []
    private(set) var probes = 0
    private var probeError: Error?
    private(set) var closed = false

    init() {
        let pair = AsyncThrowingStream<Data, Error>.makeStream()
        output = pair.stream
        continuation = pair.continuation
    }

    func push(_ data: Data) {
        continuation.yield(data)
    }

    func failProbes(_ error: Error) {
        probeError = error
    }

    func write(_ data: Data) async throws {
        writes.append(data)
    }

    func resize(columns: Int, rows: Int, pixelWidth: Int, pixelHeight: Int) async throws {
        resizes.append((columns, rows))
    }

    func probeKeepAlive() async throws {
        probes += 1
        if let probeError {
            throw probeError
        }
    }

    func close() async {
        closed = true
        continuation.finish()
    }
}
