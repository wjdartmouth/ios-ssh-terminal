import Foundation

/// Editable host fields. Secret text is held only while the editor is open.
public struct ProfileDraft: Equatable, Sendable {
    public var displayName: String
    public var hostname: String
    public var port: String
    public var username: String
    public var authentication: AuthenticationKind
    public var password: String
    public var hasStoredPassword: Bool
    public var privateKey: String
    public var passphrase: String
    public var hasStoredPrivateKey: Bool
    public var hasStoredPassphrase: Bool
    public var allowLegacyAlgorithms: Bool

    public init(
        displayName: String = "",
        hostname: String = "",
        port: String = "22",
        username: String = "",
        authentication: AuthenticationKind = .password,
        password: String = "",
        hasStoredPassword: Bool = false,
        privateKey: String = "",
        passphrase: String = "",
        hasStoredPrivateKey: Bool = false,
        hasStoredPassphrase: Bool = false,
        allowLegacyAlgorithms: Bool = false
    ) {
        self.displayName = displayName
        self.hostname = hostname
        self.port = port
        self.username = username
        self.authentication = authentication
        self.password = password
        self.hasStoredPassword = hasStoredPassword
        self.privateKey = privateKey
        self.passphrase = passphrase
        self.hasStoredPrivateKey = hasStoredPrivateKey
        self.hasStoredPassphrase = hasStoredPassphrase
        self.allowLegacyAlgorithms = allowLegacyAlgorithms
    }

    public static func make(
        from profile: HostProfile,
        hasStoredPassword: Bool,
        hasStoredPrivateKey: Bool,
        hasStoredPassphrase: Bool
    ) -> ProfileDraft {
        ProfileDraft(
            displayName: profile.displayName,
            hostname: profile.hostname,
            port: String(profile.port),
            username: profile.username,
            authentication: profile.authentication,
            hasStoredPassword: hasStoredPassword,
            hasStoredPrivateKey: hasStoredPrivateKey,
            hasStoredPassphrase: hasStoredPassphrase,
            allowLegacyAlgorithms: profile.allowLegacyAlgorithms
        )
    }
}

public struct ProfileIssue: Equatable, Sendable, Identifiable {
    public enum Field: String, Equatable, Sendable {
        case displayName
        case hostname
        case port
        case username
        case password
        case privateKey
        case passphrase
    }

    public var field: Field
    public var message: String
    public var id: String { field.rawValue }

    public init(field: Field, message: String) {
        self.field = field
        self.message = message
    }
}
