import Foundation

/// A saved SSH destination. Secrets are never stored on this value.
public struct HostProfile: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var displayName: String
    public var hostname: String
    public var port: Int
    public var username: String
    public var authentication: AuthenticationKind
    public var allowLegacyAlgorithms: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var lastConnectedAt: Date?

    public init(
        id: UUID,
        displayName: String,
        hostname: String,
        port: Int,
        username: String,
        authentication: AuthenticationKind,
        allowLegacyAlgorithms: Bool,
        createdAt: Date,
        updatedAt: Date,
        lastConnectedAt: Date?
    ) {
        self.id = id
        self.displayName = displayName
        self.hostname = hostname
        self.port = port
        self.username = username
        self.authentication = authentication
        self.allowLegacyAlgorithms = allowLegacyAlgorithms
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastConnectedAt = lastConnectedAt
    }

    public var title: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? hostname : trimmed
    }

    public var endpointDescription: String {
        if port == 22 {
            return "\(username)@\(hostname)"
        }
        return "\(username)@\(hostname):\(port)"
    }
}

public enum AuthenticationKind: String, Codable, Equatable, Hashable, Sendable {
    case password
    case privateKey
}
