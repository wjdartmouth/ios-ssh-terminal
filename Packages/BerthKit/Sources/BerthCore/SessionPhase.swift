import Foundation

public enum RecoveryAction: String, Codable, Equatable, Sendable {
    case retry
    case editCredentials
    case none
}

public enum SessionFailureKind: String, Codable, Equatable, Sendable {
    case invalidProfile
    case unreachable
    case timedOut
    case authenticationFailed
    case keyRejected
    case passphraseRequired
    case passphraseIncorrect
    case unsupportedKey
    case hostKeyRejected
    case remoteClosed
    case networkLost
    case keepAliveFailed
    case incompatibleServer
    case cancelled
    case unknown
}

public struct SessionFailure: Equatable, Sendable {
    public var kind: SessionFailureKind
    public var title: String
    public var message: String
    public var recovery: RecoveryAction

    public init(kind: SessionFailureKind, title: String, message: String, recovery: RecoveryAction) {
        self.kind = kind
        self.title = title
        self.message = message
        self.recovery = recovery
    }
}

public enum SessionFailureCopy {
    public static func make(kind: SessionFailureKind, detail: String?) -> SessionFailure {
        let extra = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = (extra?.isEmpty == false) ? " \(extra!)" : ""
        switch kind {
        case .invalidProfile:
            return SessionFailure(
                kind: kind,
                title: "Host is incomplete",
                message: "Add the missing host details, then connect again.\(suffix)",
                recovery: .editCredentials
            )
        case .unreachable:
            return SessionFailure(
                kind: kind,
                title: "Can't reach the server",
                message: "Check the host name, the port, and your network, then try again.\(suffix)",
                recovery: .retry
            )
        case .timedOut:
            return SessionFailure(
                kind: kind,
                title: "The connection timed out",
                message: "The server did not answer. It may be offline, or a firewall may be blocking the port.\(suffix)",
                recovery: .retry
            )
        case .authenticationFailed:
            return SessionFailure(
                kind: kind,
                title: "Sign-in failed",
                message: "The server rejected the user name or the secret. Check both, then try again.\(suffix)",
                recovery: .editCredentials
            )
        case .keyRejected:
            return SessionFailure(
                kind: kind,
                title: "The key was rejected",
                message: "The server did not accept this private key.\(suffix)",
                recovery: .editCredentials
            )
        case .passphraseRequired:
            return SessionFailure(
                kind: kind,
                title: "Passphrase needed",
                message: "This private key is encrypted. Enter its passphrase and try again.",
                recovery: .editCredentials
            )
        case .passphraseIncorrect:
            return SessionFailure(
                kind: kind,
                title: "Wrong passphrase",
                message: "The private key could not be unlocked. Check the passphrase and try again.",
                recovery: .editCredentials
            )
        case .unsupportedKey:
            return SessionFailure(
                kind: kind,
                title: "This key can't be used",
                message: suffix.isEmpty ? "Use an Ed25519 or RSA key in OpenSSH format." : extra!,
                recovery: .editCredentials
            )
        case .hostKeyRejected:
            return SessionFailure(
                kind: kind,
                title: "Host key not trusted",
                message: "The connection stopped because the server's identity was not trusted.",
                recovery: .retry
            )
        case .remoteClosed:
            return SessionFailure(
                kind: kind,
                title: "The session ended",
                message: "The server closed the connection. You can reconnect.\(suffix)",
                recovery: .retry
            )
        case .networkLost:
            return SessionFailure(
                kind: kind,
                title: "The connection dropped",
                message: "Berth lost contact with the server. You can reconnect.\(suffix)",
                recovery: .retry
            )
        case .keepAliveFailed:
            return SessionFailure(
                kind: kind,
                title: "The server stopped answering",
                message: "Keep-alive checks failed. The network may have dropped. You can reconnect.",
                recovery: .retry
            )
        case .incompatibleServer:
            return SessionFailure(
                kind: kind,
                title: "Couldn't negotiate encryption",
                message: "This server may only offer older algorithms. Turn on legacy algorithms for the host and try again.\(suffix)",
                recovery: .editCredentials
            )
        case .cancelled:
            return SessionFailure(
                kind: kind,
                title: "Cancelled",
                message: "The connection was cancelled.",
                recovery: .none
            )
        case .unknown:
            return SessionFailure(
                kind: kind,
                title: "Something went wrong",
                message: suffix.isEmpty ? "The connection failed. You can try again." : extra!,
                recovery: .retry
            )
        }
    }
}

public struct ConnectedSession: Equatable, Sendable {
    public var startedAt: Date
    public var columns: Int
    public var rows: Int
    public var remoteTitle: String?

    public init(startedAt: Date, columns: Int, rows: Int, remoteTitle: String?) {
        self.startedAt = startedAt
        self.columns = columns
        self.rows = rows
        self.remoteTitle = remoteTitle
    }
}

public struct PresentedHostKey: Equatable, Sendable {
    public var record: HostKeyRecord
    public var decision: HostTrustDecision

    public init(record: HostKeyRecord, decision: HostTrustDecision) {
        self.record = record
        self.decision = decision
    }
}

public enum SessionPhase: Equatable, Sendable {
    case idle
    case connecting
    case awaitingHostTrust(PresentedHostKey)
    case connected(ConnectedSession)
    case disconnecting
    case failed(SessionFailure)
}

public enum SessionEvent: Equatable, Sendable {
    case connectRequested
    case hostKeyPresented(PresentedHostKey)
    case hostKeyAccepted
    case hostKeyRejected
    case shellReady(columns: Int, rows: Int, at: Date)
    case titleChanged(String)
    case resize(columns: Int, rows: Int)
    case disconnectRequested
    case transportClosed
    case failed(SessionFailure)
    case dismissError
}

public enum SessionReducer {
    public static func reduce(_ phase: SessionPhase, _ event: SessionEvent) -> SessionPhase {
        switch (phase, event) {
        case (.disconnecting, .failed), (.disconnecting, .transportClosed):
            return .idle
        case (.idle, .failed(let failure)):
            return .failed(failure)
        case (_, .failed(let failure)):
            switch phase {
            case .disconnecting:
                return phase
            default:
                return .failed(failure)
            }
        case (.idle, .connectRequested), (.failed, .connectRequested), (.connected, .connectRequested):
            return .connecting
        case (.connecting, .hostKeyPresented(let presented)):
            return .awaitingHostTrust(presented)
        case (.awaitingHostTrust, .hostKeyAccepted):
            return .connecting
        case (.awaitingHostTrust, .hostKeyRejected):
            return .failed(SessionFailureCopy.make(kind: .hostKeyRejected, detail: nil))
        case (.connecting, .shellReady(let columns, let rows, let at)):
            return .connected(ConnectedSession(startedAt: at, columns: columns, rows: rows, remoteTitle: nil))
        case (.connected(var session), .resize(let columns, let rows)):
            session.columns = columns
            session.rows = rows
            return .connected(session)
        case (.connected(var session), .titleChanged(let title)):
            session.remoteTitle = title
            return .connected(session)
        case (.connected, .disconnectRequested),
             (.connecting, .disconnectRequested),
             (.awaitingHostTrust, .disconnectRequested),
             (.failed, .disconnectRequested):
            return .disconnecting
        case (.connected, .transportClosed), (.connecting, .transportClosed):
            return .failed(SessionFailureCopy.make(kind: .remoteClosed, detail: nil))
        case (.failed, .dismissError):
            return .idle
        case (.idle, .dismissError):
            return .idle
        default:
            return phase
        }
    }
}
