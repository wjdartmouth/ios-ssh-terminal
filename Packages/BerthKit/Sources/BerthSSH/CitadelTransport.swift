import BerthCore
import Citadel
import Foundation
import NIOCore
import NIOSSH
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct CitadelTransport: SSHTransport {
    public init() {}

    public func connect(_ request: SSHConnectRequest, trust: any HostTrustDeciding) async throws -> any SSHChannel {
        let identity: LoadedIdentity
        do {
            identity = try SSHAuthenticationBuilder.load(profile: request.profile, credential: request.credential)
        } catch let error as SSHTransportError {
            throw error
        } catch {
            throw SSHTransportError.keyRejected("The saved secret could not be read.")
        }

        let username = request.profile.username
        let callback = HostKeyCallback(hostname: request.profile.hostname, port: request.profile.port, trust: trust)
        var settings = SSHClientSettings(
            host: request.profile.hostname,
            port: request.profile.port,
            authenticationMethod: { identity.method(username: username) },
            hostKeyValidator: .custom(callback)
        )
        if request.profile.allowLegacyAlgorithms {
            settings.algorithms = .all
        }
        settings.connectTimeout = .seconds(20)

        let client: SSHClient
        do {
            client = try await SSHClient.connect(to: settings)
        } catch let error as SSHTransportError {
            throw error
        } catch {
            throw Self.map(error)
        }

        let geometry = TerminalGeometry.clamped(columns: request.columns, rows: request.rows)
        let pty = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true,
            term: "xterm-256color",
            terminalCharacterWidth: geometry.columns,
            terminalRowHeight: geometry.rows,
            terminalPixelWidth: max(request.pixelWidth, 0),
            terminalPixelHeight: max(request.pixelHeight, 0),
            terminalModes: SSHTerminalModes([
                .ECHO: 1,
                .ICANON: 1,
                .ISIG: 1,
            ])
        )

        let box = SSHClientBox(client)
        let channel = CitadelChannel()
        let task = Task {
            do {
                try await box.client.withPTY(pty) { inbound, outbound in
                    try await channel.pump(inbound: inbound, outbound: outbound)
                }
                await channel.finish(nil)
            } catch {
                await channel.finish(error)
            }
            await box.close()
        }
        await channel.attach(task) {
            await box.close()
        }
        do {
            try await channel.waitUntilReady()
        } catch {
            task.cancel()
            await channel.close()
            throw Self.map(error)
        }
        return channel
    }

    static func map(_ error: Error) -> SSHTransportError {
        if let transport = error as? SSHTransportError {
            return transport
        }
        if error is InvalidHostKey || error is SSHTransportError {
            return .hostKeyRejected
        }
        if error is AuthenticationFailed {
            return .authenticationFailed
        }
        if let client = error as? SSHClientError {
            switch client {
            case .allAuthenticationOptionsFailed, .unsupportedPasswordAuthentication, .unsupportedPrivateKeyAuthentication:
                return .authenticationFailed
            default:
                break
            }
        }
        if let io = error as? IOError {
            switch Int32(io.errnoCode) {
            case ECONNREFUSED:
                return .unreachable("The server refused the connection.")
            case ETIMEDOUT:
                return .timedOut
            case EHOSTUNREACH, ENETUNREACH:
                return .unreachable("The network could not reach the server.")
            case ECONNRESET, ENOTCONN, EPIPE:
                return .networkLost
            default:
                break
            }
        }
        let text = String(describing: error).lowercased()
        if text.contains("timed out") || text.contains("timeout") || text.contains("connecttimeout") {
            return .timedOut
        }
        if text.contains("connection refused") {
            return .unreachable("The server refused the connection.")
        }
        if text.contains("nodename nor servname")
            || text.contains("name or service not known")
            || text.contains("unknown host")
            || text.contains("failed to lookup") {
            return .unreachable("The host name could not be resolved.")
        }
        if text.contains("authentication") || text.contains("auth fail") {
            return .authenticationFailed
        }
        if text.contains("handshake") || text.contains("algorithm") || text.contains("key exchange") {
            return .incompatibleServer(nilDetail(error))
        }
        return .underlying(nilDetail(error))
    }

    private static func nilDetail(_ error: Error) -> String {
        let described = String(describing: error)
        if described.count > 240 {
            return String(described.prefix(240))
        }
        return described
    }
}

private final class HostKeyCallback: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let hostname: String
    let port: Int
    let trust: any HostTrustDeciding

    init(hostname: String, port: Int, trust: any HostTrustDeciding) {
        self.hostname = hostname
        self.port = port
        self.trust = trust
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let record = HostKeyMaterial.record(hostname: hostname, port: port, key: hostKey)
        let trust = self.trust
        validationCompletePromise.completeWithTask {
            try await trust.evaluate(record)
        }
    }
}
