import Citadel
import Crypto
import Foundation
import BerthCore

enum LoadedIdentity {
    case password(String)
    case ed25519(Curve25519.Signing.PrivateKey)
    case rsa(Insecure.RSA.PrivateKey)
    case p256(P256.Signing.PrivateKey)
    case p384(P384.Signing.PrivateKey)
    case p521(P521.Signing.PrivateKey)

    func method(username: String) -> SSHAuthenticationMethod {
        switch self {
        case .password(let password):
            return .passwordBased(username: username, password: password)
        case .ed25519(let key):
            return .ed25519(username: username, privateKey: key)
        case .rsa(let key):
            return .rsa(username: username, privateKey: key)
        case .p256(let key):
            return .p256(username: username, privateKey: key)
        case .p384(let key):
            return .p384(username: username, privateKey: key)
        case .p521(let key):
            return .p521(username: username, privateKey: key)
        }
    }
}

public enum SSHAuthenticationBuilder {
    /// Builds a fresh authentication method on every call. Citadel consumes a method as it offers it.
    public static func makeMethod(username: String, profile: HostProfile, credential: SavedCredential) throws -> SSHAuthenticationMethod {
        try load(profile: profile, credential: credential).method(username: username)
    }

    static func load(profile: HostProfile, credential: SavedCredential) throws -> LoadedIdentity {
        switch profile.authentication {
        case .password:
            guard let password = credential.password, !password.isEmpty else {
                throw SSHTransportError.authenticationFailed
            }
            return .password(password)
        case .privateKey:
            guard let pem = credential.privateKeyPEM else {
                throw SSHTransportError.keyRejected("The private key is missing.")
            }
            return try loadKey(pem, passphrase: credential.passphrase)
        }
    }

    static func loadKey(_ raw: String, passphrase: String?) throws -> LoadedIdentity {
        let text = PrivateKeyInspector.normalize(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        let inspected = PrivateKeyInspector.inspect(text)
        let secret = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }

        switch inspected {
        case .openSSH(let header):
            if header.keyType.hasPrefix("ecdsa-") || (header.keyType != "ssh-ed25519" && header.keyType != "ssh-rsa") {
                throw SSHTransportError.unsupportedKey("Use an Ed25519 or RSA key in OpenSSH format.")
            }
            if header.isEncrypted && secret == nil {
                throw SSHTransportError.passphraseRequired
            }
            do {
                if header.keyType == "ssh-ed25519" {
                    return .ed25519(try Curve25519.Signing.PrivateKey(sshEd25519: text, decryptionKey: secret))
                }
                return .rsa(try Insecure.RSA.PrivateKey(sshRsa: text, decryptionKey: secret))
            } catch {
                if header.isEncrypted {
                    throw SSHTransportError.passphraseIncorrect
                }
                throw SSHTransportError.keyRejected("The private key could not be read.")
            }
        case .pkcs8, .sec1EC:
            if let key = try? P256.Signing.PrivateKey(pemRepresentation: text) {
                return .p256(key)
            }
            if let key = try? P384.Signing.PrivateKey(pemRepresentation: text) {
                return .p384(key)
            }
            if let key = try? P521.Signing.PrivateKey(pemRepresentation: text) {
                return .p521(key)
            }
            throw SSHTransportError.unsupportedKey("This PKCS#8 key is not a P-256, P-384, or P-521 key Berth can use.")
        case .pkcs1RSA:
            throw SSHTransportError.unsupportedKey("Convert this PKCS#1 RSA key to OpenSSH format with ssh-keygen -p -m openssh -f yourkey.")
        case .encryptedPKCS8:
            throw SSHTransportError.unsupportedKey("Encrypted PKCS#8 keys are not supported. Export an OpenSSH private key.")
        case .malformedOpenSSH:
            throw SSHTransportError.keyRejected("The OpenSSH private key is malformed.")
        case .unrecognized:
            throw SSHTransportError.keyRejected("This does not look like a private key.")
        }
    }
}
