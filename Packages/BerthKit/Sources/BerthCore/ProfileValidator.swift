import Foundation

public enum ProfileValidator {
    public static func issues(in draft: ProfileDraft) -> [ProfileIssue] {
        var issues: [ProfileIssue] = []
        let displayName = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if displayName.count > 80 {
            issues.append(ProfileIssue(field: .displayName, message: "Use a display name of 80 characters or fewer."))
        }

        let hostname = draft.hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        if hostname.isEmpty {
            issues.append(ProfileIssue(field: .hostname, message: "Enter a host name or IP address."))
        } else if hostname.contains("://") {
            issues.append(ProfileIssue(field: .hostname, message: "Enter the host only, without ssh://."))
        } else if hostname.contains(where: \.isWhitespace) || hostname.contains(where: \.isNewline) {
            issues.append(ProfileIssue(field: .hostname, message: "The host cannot contain spaces."))
        } else if hostname.count > 253 {
            issues.append(ProfileIssue(field: .hostname, message: "That host name is too long."))
        } else if hostname.unicodeScalars.contains(where: { !allowedHostScalars.contains($0) }) {
            issues.append(ProfileIssue(field: .hostname, message: "Use a host name or an IP address."))
        }

        let portText = draft.port.trimmingCharacters(in: .whitespacesAndNewlines)
        if portText.isEmpty {
            issues.append(ProfileIssue(field: .port, message: "Enter a port."))
        } else if let port = Int(portText), (1...65535).contains(port), portText.allSatisfy(\.isNumber) {
            // valid
        } else {
            issues.append(ProfileIssue(field: .port, message: "Use a port from 1 to 65535."))
        }

        let username = draft.username.trimmingCharacters(in: .whitespacesAndNewlines)
        if username.isEmpty {
            issues.append(ProfileIssue(field: .username, message: "Enter a user name."))
        } else if username.contains(where: { $0.isWhitespace || $0.isNewline }) {
            issues.append(ProfileIssue(field: .username, message: "The user name cannot contain spaces."))
        } else if username.count > 128 {
            issues.append(ProfileIssue(field: .username, message: "That user name is too long."))
        }

        switch draft.authentication {
        case .password:
            if draft.password.isEmpty && !draft.hasStoredPassword {
                issues.append(ProfileIssue(field: .password, message: "Enter the password for this host."))
            }
        case .privateKey:
            let key = PrivateKeyInspector.normalize(draft.privateKey).trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty {
                if !draft.hasStoredPrivateKey {
                    issues.append(ProfileIssue(field: .privateKey, message: "Paste a private key or import one."))
                }
            } else {
                switch PrivateKeyInspector.inspect(key) {
                case .unrecognized:
                    issues.append(ProfileIssue(field: .privateKey, message: "This does not look like a private key."))
                case .malformedOpenSSH:
                    issues.append(ProfileIssue(field: .privateKey, message: "This OpenSSH key looks damaged."))
                case .encryptedPKCS8:
                    issues.append(ProfileIssue(field: .privateKey, message: "Encrypted PKCS#8 keys are not supported. Export an OpenSSH key."))
                case .pkcs1RSA:
                    issues.append(ProfileIssue(field: .privateKey, message: "Convert this PKCS#1 key to OpenSSH format."))
                case .openSSH(let header):
                    if header.keyType.hasPrefix("ecdsa-") {
                        issues.append(ProfileIssue(field: .privateKey, message: "Use an Ed25519 or RSA key. OpenSSH ECDSA keys are not supported."))
                    } else if header.keyType != "ssh-ed25519" && header.keyType != "ssh-rsa" {
                        issues.append(ProfileIssue(field: .privateKey, message: "This \(header.displayName) key is not supported."))
                    } else if header.isEncrypted && draft.passphrase.isEmpty {
                        issues.append(ProfileIssue(field: .passphrase, message: "This key is encrypted. Enter its passphrase."))
                    }
                case .pkcs8, .sec1EC:
                    break
                }
            }
        }
        return issues
    }

    private static let allowedHostScalars: Set<Unicode.Scalar> = {
        var set = Set<Unicode.Scalar>()
        for scalar in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_:[]".unicodeScalars {
            set.insert(scalar)
        }
        return set
    }()
}
