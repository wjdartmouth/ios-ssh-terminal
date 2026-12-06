import Foundation

public enum SecretKind: String, Codable, Equatable, Hashable, Sendable {
    case password
    case privateKey
    case passphrase
}

public struct SecretAccount: Equatable, Hashable, Sendable {
    public var profileID: UUID
    public var kind: SecretKind

    public init(profileID: UUID, kind: SecretKind) {
        self.profileID = profileID
        self.kind = kind
    }

    public var account: String {
        "\(profileID.uuidString).\(kind.rawValue)"
    }
}

public struct SecretFlags: Equatable, Sendable {
    public var hasPassword: Bool
    public var hasPrivateKey: Bool
    public var hasPassphrase: Bool

    public init(hasPassword: Bool, hasPrivateKey: Bool, hasPassphrase: Bool) {
        self.hasPassword = hasPassword
        self.hasPrivateKey = hasPrivateKey
        self.hasPassphrase = hasPassphrase
    }
}

public struct SavedCredential: Equatable, Sendable {
    public var password: String?
    public var privateKeyPEM: String?
    public var passphrase: String?

    public init(password: String? = nil, privateKeyPEM: String? = nil, passphrase: String? = nil) {
        self.password = password
        self.privateKeyPEM = privateKeyPEM
        self.passphrase = passphrase
    }
}

public enum CredentialError: Error, Equatable, Sendable {
    case missingPassword
    case missingPrivateKey
}

public protocol SecretStoring: Sendable {
    func set(_ data: Data, for account: SecretAccount) throws
    func data(for account: SecretAccount) throws -> Data?
    func remove(_ account: SecretAccount) throws
}

extension SecretStoring {
    public func removeAll(profileID: UUID) throws {
        for kind in [SecretKind.password, .privateKey, .passphrase] {
            try remove(SecretAccount(profileID: profileID, kind: kind))
        }
    }

    public func contains(_ account: SecretAccount) throws -> Bool {
        guard let data = try data(for: account) else { return false }
        return !data.isEmpty
    }
}

public final class MemorySecretStore: SecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    public init() {}

    public func set(_ data: Data, for account: SecretAccount) throws {
        lock.lock()
        values[account.account] = data
        lock.unlock()
    }

    public func data(for account: SecretAccount) throws -> Data? {
        lock.lock()
        let value = values[account.account]
        lock.unlock()
        return value
    }

    public func remove(_ account: SecretAccount) throws {
        lock.lock()
        values.removeValue(forKey: account.account)
        lock.unlock()
    }
}
