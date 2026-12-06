import Foundation

/// What Berth can tell about a pasted private key before trying to decrypt it.
public enum InspectedPrivateKey: Equatable, Sendable {
    case openSSH(OpenSSHKeyHeader)
    case pkcs8
    case pkcs1RSA
    case sec1EC
    case encryptedPKCS8
    case malformedOpenSSH
    case unrecognized

    public var summary: String? {
        switch self {
        case .openSSH(let header):
            let lock = header.isEncrypted ? "encrypted" : "not encrypted"
            return "\(header.displayName) OpenSSH key, \(lock)."
        case .pkcs8:
            return "PKCS#8 private key."
        case .pkcs1RSA:
            return "PKCS#1 RSA key. Re-save it as OpenSSH to use it."
        case .sec1EC:
            return "SEC 1 EC private key."
        case .encryptedPKCS8:
            return "Encrypted PKCS#8 key. Export an OpenSSH key instead."
        case .malformedOpenSSH:
            return "This OpenSSH key looks damaged."
        case .unrecognized:
            return nil
        }
    }
}

public struct OpenSSHKeyHeader: Equatable, Sendable {
    public var cipher: String
    public var kdf: String
    public var keyType: String
    public var isEncrypted: Bool

    public var displayName: String {
        switch keyType {
        case "ssh-ed25519":
            return "Ed25519"
        case "ssh-rsa":
            return "RSA"
        case "ecdsa-sha2-nistp256":
            return "ECDSA P-256"
        case "ecdsa-sha2-nistp384":
            return "ECDSA P-384"
        case "ecdsa-sha2-nistp521":
            return "ECDSA P-521"
        default:
            return keyType
        }
    }
}

public enum PrivateKeyInspector {
    public static func inspect(_ raw: String) -> InspectedPrivateKey {
        let text = normalize(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .unrecognized }
        if text.contains("-----BEGIN OPENSSH PRIVATE KEY-----") {
            return parseOpenSSH(text)
        }
        if text.contains("-----BEGIN ENCRYPTED PRIVATE KEY-----") {
            return .encryptedPKCS8
        }
        if text.contains("-----BEGIN RSA PRIVATE KEY-----") {
            return .pkcs1RSA
        }
        if text.contains("-----BEGIN EC PRIVATE KEY-----") {
            return .sec1EC
        }
        if text.contains("-----BEGIN PRIVATE KEY-----") {
            return .pkcs8
        }
        return .unrecognized
    }

    public static func normalize(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func parseOpenSSH(_ text: String) -> InspectedPrivateKey {
        var body = text.replacingOccurrences(of: "\n", with: "")
        let begin = "-----BEGIN OPENSSH PRIVATE KEY-----"
        let end = "-----END OPENSSH PRIVATE KEY-----"
        guard body.hasPrefix(begin), body.hasSuffix(end) else {
            return .malformedOpenSSH
        }
        body.removeFirst(begin.count)
        body.removeLast(end.count)
        guard let data = Data(base64Encoded: body) else {
            return .malformedOpenSSH
        }

        var cursor = Cursor(data: data)
        let magic = Data("openssh-key-v1\u{0}".utf8)
        guard cursor.take(magic.count) == magic else {
            return .malformedOpenSSH
        }
        guard
            let cipher = cursor.string().flatMap({ String(data: $0, encoding: .utf8) }),
            let kdf = cursor.string().flatMap({ String(data: $0, encoding: .utf8) }),
            cursor.string() != nil,
            cursor.uint32() == 1,
            let publicKey = cursor.string()
        else {
            return .malformedOpenSSH
        }

        var publicCursor = Cursor(data: publicKey)
        guard let keyTypeData = publicCursor.string(), let keyType = String(data: keyTypeData, encoding: .utf8) else {
            return .malformedOpenSSH
        }
        return .openSSH(
            OpenSSHKeyHeader(
                cipher: cipher,
                kdf: kdf,
                keyType: keyType,
                isEncrypted: cipher != "none"
            )
        )
    }
}

private struct Cursor {
    var data: Data
    var offset = 0

    mutating func take(_ count: Int) -> Data? {
        guard offset + count <= data.count else { return nil }
        let slice = data.subdata(in: offset..<(offset + count))
        offset += count
        return slice
    }

    mutating func uint32() -> UInt32? {
        guard let bytes = take(4), bytes.count == 4 else { return nil }
        return bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    mutating func string() -> Data? {
        guard let length = uint32() else { return nil }
        return take(Int(length))
    }
}
