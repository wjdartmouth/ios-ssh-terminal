import Foundation

/// A trusted server identity. The public key is not a secret.
public struct HostKeyRecord: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var hostname: String
    public var port: Int
    public var keyType: String
    public var publicKeyBlobBase64: String
    public var fingerprintSHA256: String
    public var trustedAt: Date

    public init(
        hostname: String,
        port: Int,
        keyType: String,
        publicKeyBlobBase64: String,
        fingerprintSHA256: String,
        trustedAt: Date
    ) {
        self.hostname = hostname
        self.port = port
        self.keyType = keyType
        self.publicKeyBlobBase64 = publicKeyBlobBase64
        self.fingerprintSHA256 = fingerprintSHA256
        self.trustedAt = trustedAt
    }

    public var id: String { "\(hostname)|\(port)|\(keyType)" }
}

public enum HostTrustDecision: Equatable, Sendable {
    case trusted(HostKeyRecord)
    case firstUse(HostKeyRecord)
    case mismatch(stored: HostKeyRecord, presented: HostKeyRecord)
}

public enum HostTrust {
    /// Match OpenSSH: host name, port, and key type are compared exactly.
    public static func decide(presented: HostKeyRecord, known: [HostKeyRecord]) -> HostTrustDecision {
        let matches = known.filter {
            $0.hostname == presented.hostname && $0.port == presented.port && $0.keyType == presented.keyType
        }
        guard let stored = matches.first else {
            return .firstUse(presented)
        }
        if stored.publicKeyBlobBase64 == presented.publicKeyBlobBase64 {
            return .trusted(stored)
        }
        return .mismatch(stored: stored, presented: presented)
    }
}

public actor KnownHostStore {
    public nonisolated let fileURL: URL
    private var records: [HostKeyRecord]

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            records = try BerthJSON.makeDecoder().decode(Snapshot.self, from: data).records
        } else {
            records = []
        }
    }

    public func all() -> [HostKeyRecord] {
        records
    }

    public func trust(_ record: HostKeyRecord) throws {
        records.removeAll { $0.id == record.id }
        records.append(record)
        try persist()
    }

    public func remove(hostname: String, port: Int) throws {
        records.removeAll { $0.hostname == hostname && $0.port == port }
        try persist()
    }

    public func remove(id: String) throws {
        records.removeAll { $0.id == id }
        try persist()
    }

    private func persist() throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try BerthJSON.makeEncoder().encode(Snapshot(version: 1, records: records))
        try data.write(to: fileURL, options: .atomic)
    }

    private struct Snapshot: Codable {
        var version: Int
        var records: [HostKeyRecord]
    }
}
