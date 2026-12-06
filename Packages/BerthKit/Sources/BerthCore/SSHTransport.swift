import Foundation

public struct SSHConnectRequest: Equatable, Sendable {
    public var profile: HostProfile
    public var credential: SavedCredential
    public var columns: Int
    public var rows: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var keepAliveSeconds: Int

    public init(
        profile: HostProfile,
        credential: SavedCredential,
        columns: Int,
        rows: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        keepAliveSeconds: Int
    ) {
        self.profile = profile
        self.credential = credential
        self.columns = columns
        self.rows = rows
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.keepAliveSeconds = keepAliveSeconds
    }
}

public enum SSHTransportError: Error, Equatable, Sendable {
    case unreachable(String)
    case timedOut
    case authenticationFailed
    case keyRejected(String)
    case passphraseRequired
    case passphraseIncorrect
    case unsupportedKey(String)
    case hostKeyRejected
    case remoteClosed
    case networkLost
    case incompatibleServer(String)
    case cancelled
    case underlying(String)

    public var failure: SessionFailure {
        switch self {
        case .unreachable(let detail):
            return SessionFailureCopy.make(kind: .unreachable, detail: detail)
        case .timedOut:
            return SessionFailureCopy.make(kind: .timedOut, detail: nil)
        case .authenticationFailed:
            return SessionFailureCopy.make(kind: .authenticationFailed, detail: nil)
        case .keyRejected(let detail):
            return SessionFailureCopy.make(kind: .keyRejected, detail: detail)
        case .passphraseRequired:
            return SessionFailureCopy.make(kind: .passphraseRequired, detail: nil)
        case .passphraseIncorrect:
            return SessionFailureCopy.make(kind: .passphraseIncorrect, detail: nil)
        case .unsupportedKey(let detail):
            return SessionFailureCopy.make(kind: .unsupportedKey, detail: detail)
        case .hostKeyRejected:
            return SessionFailureCopy.make(kind: .hostKeyRejected, detail: nil)
        case .remoteClosed:
            return SessionFailureCopy.make(kind: .remoteClosed, detail: nil)
        case .networkLost:
            return SessionFailureCopy.make(kind: .networkLost, detail: nil)
        case .incompatibleServer(let detail):
            return SessionFailureCopy.make(kind: .incompatibleServer, detail: detail)
        case .cancelled:
            return SessionFailureCopy.make(kind: .cancelled, detail: nil)
        case .underlying(let detail):
            return SessionFailureCopy.make(kind: .unknown, detail: detail)
        }
    }
}

public protocol SSHChannel: Sendable {
    var output: AsyncThrowingStream<Data, Error> { get }
    func write(_ data: Data) async throws
    func resize(columns: Int, rows: Int, pixelWidth: Int, pixelHeight: Int) async throws
    func probeKeepAlive() async throws
    func close() async
}

public protocol HostTrustDeciding: Sendable {
    func evaluate(_ record: HostKeyRecord) async throws
}

public protocol SSHTransport: Sendable {
    func connect(_ request: SSHConnectRequest, trust: any HostTrustDeciding) async throws -> any SSHChannel
}

public protocol ClockSleeping: Sendable {
    func sleep(seconds: TimeInterval) async throws
}

public struct ContinuousSleeper: ClockSleeping {
    public init() {}

    public func sleep(seconds: TimeInterval) async throws {
        guard seconds > 0 else { return }
        let nanos = UInt64(min(seconds, 24 * 60 * 60) * 1_000_000_000)
        try await Task.sleep(nanoseconds: nanos)
    }
}

public enum ConnectionPreflight {
    public static func failure(profile: HostProfile, credential: SavedCredential) -> SessionFailure? {
        switch profile.authentication {
        case .password:
            if credential.password?.isEmpty != false {
                return SessionFailureCopy.make(kind: .invalidProfile, detail: "The password is missing from the Keychain.")
            }
        case .privateKey:
            if credential.privateKeyPEM?.isEmpty != false {
                return SessionFailureCopy.make(kind: .invalidProfile, detail: "The private key is missing from the Keychain.")
            }
        }
        if profile.hostname.isEmpty || profile.username.isEmpty || !(1...65535).contains(profile.port) {
            return SessionFailureCopy.make(kind: .invalidProfile, detail: nil)
        }
        return nil
    }
}
