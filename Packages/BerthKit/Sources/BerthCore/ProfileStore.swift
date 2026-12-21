import Foundation

public enum ProfileSaveError: Error, Equatable {
    case invalid(ProfileIssue)
    case missing
}

public actor ProfileStore {
    public nonisolated let fileURL: URL
    private var profiles: [HostProfile]

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            let snapshot = try BerthJSON.makeDecoder().decode(Snapshot.self, from: data)
            profiles = snapshot.profiles
        } else {
            profiles = []
        }
    }

    public func all() -> [HostProfile] {
        profiles.sorted { lhs, rhs in
            switch (lhs.lastConnectedAt, rhs.lastConnectedAt) {
            case let (left?, right?) where left != right:
                return left > right
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }
    }

    public func profile(id: UUID) -> HostProfile? {
        profiles.first { $0.id == id }
    }

    public func secretFlags(for profile: HostProfile, secrets: any SecretStoring) throws -> SecretFlags {
        SecretFlags(
            hasPassword: try secrets.contains(SecretAccount(profileID: profile.id, kind: .password)),
            hasPrivateKey: try secrets.contains(SecretAccount(profileID: profile.id, kind: .privateKey)),
            hasPassphrase: try secrets.contains(SecretAccount(profileID: profile.id, kind: .passphrase))
        )
    }

    public func credential(for profile: HostProfile, secrets: any SecretStoring) throws -> SavedCredential {
        switch profile.authentication {
        case .password:
            guard
                let data = try secrets.data(for: SecretAccount(profileID: profile.id, kind: .password)),
                let password = String(data: data, encoding: .utf8),
                !password.isEmpty
            else {
                throw CredentialError.missingPassword
            }
            return SavedCredential(password: password)
        case .privateKey:
            guard
                let data = try secrets.data(for: SecretAccount(profileID: profile.id, kind: .privateKey)),
                let pem = String(data: data, encoding: .utf8),
                !pem.isEmpty
            else {
                throw CredentialError.missingPrivateKey
            }
            let passData = try secrets.data(for: SecretAccount(profileID: profile.id, kind: .passphrase))
            let passphrase = passData.flatMap { String(data: $0, encoding: .utf8) }
            return SavedCredential(privateKeyPEM: pem, passphrase: passphrase)
        }
    }

    @discardableResult
    public func save(
        draft: ProfileDraft,
        existingID: UUID?,
        secrets: any SecretStoring,
        now: Date = Date()
    ) throws -> HostProfile {
        if let issue = ProfileValidator.issues(in: draft).first {
            throw ProfileSaveError.invalid(issue)
        }
        let id = existingID ?? UUID()
        let existing = profiles.first { $0.id == id }
        guard existingID == nil || existing != nil else {
            throw ProfileSaveError.missing
        }
        let port = Int(draft.port.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 22
        let profile = HostProfile(
            id: id,
            displayName: draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            hostname: draft.hostname.trimmingCharacters(in: .whitespacesAndNewlines),
            port: port,
            username: draft.username.trimmingCharacters(in: .whitespacesAndNewlines),
            authentication: draft.authentication,
            allowLegacyAlgorithms: draft.allowLegacyAlgorithms,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now,
            lastConnectedAt: existing?.lastConnectedAt
        )
        let previousProfiles = profiles
        let previousSecrets = try snapshotSecrets(profileID: id, secrets: secrets)
        do {
            try writeSecrets(draft: draft, profileID: id, previous: existing, secrets: secrets)
            if let index = profiles.firstIndex(where: { $0.id == id }) {
                profiles[index] = profile
            } else {
                profiles.append(profile)
            }
            try persist()
        } catch {
            profiles = previousProfiles
            try? restoreSecrets(previousSecrets, profileID: id, secrets: secrets)
            throw error
        }
        return profile
    }

    public func delete(id: UUID, secrets: any SecretStoring) throws {
        guard profiles.contains(where: { $0.id == id }) else {
            throw ProfileSaveError.missing
        }
        let previous = profiles
        profiles.removeAll { $0.id == id }
        do {
            try persist()
        } catch {
            profiles = previous
            throw error
        }
        try secrets.removeAll(profileID: id)
    }

    @discardableResult
    public func duplicate(id: UUID, secrets: any SecretStoring, now: Date = Date()) throws -> HostProfile {
        guard let existing = profiles.first(where: { $0.id == id }) else {
            throw ProfileSaveError.missing
        }
        let copyID = UUID()
        var copy = existing
        copy.id = copyID
        copy.displayName = existing.displayName.isEmpty ? "" : "\(existing.displayName) copy"
        copy.createdAt = now
        copy.updatedAt = now
        copy.lastConnectedAt = nil
        for kind in [SecretKind.password, .privateKey, .passphrase] {
            let source = SecretAccount(profileID: existing.id, kind: kind)
            if let data = try secrets.data(for: source), !data.isEmpty {
                try secrets.set(data, for: SecretAccount(profileID: copyID, kind: kind))
            }
        }
        profiles.append(copy)
        do {
            try persist()
        } catch {
            profiles.removeAll { $0.id == copyID }
            try? secrets.removeAll(profileID: copyID)
            throw error
        }
        return copy
    }

    public func markConnected(id: UUID, at date: Date) throws {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            throw ProfileSaveError.missing
        }
        profiles[index].lastConnectedAt = date
        profiles[index].updatedAt = date
        try persist()
    }

    private func writeSecrets(
        draft: ProfileDraft,
        profileID: UUID,
        previous: HostProfile?,
        secrets: any SecretStoring
    ) throws {
        switch draft.authentication {
        case .password:
            try secrets.remove(SecretAccount(profileID: profileID, kind: .privateKey))
            try secrets.remove(SecretAccount(profileID: profileID, kind: .passphrase))
            if !draft.password.isEmpty {
                try secrets.set(Data(draft.password.utf8), for: SecretAccount(profileID: profileID, kind: .password))
            }
        case .privateKey:
            try secrets.remove(SecretAccount(profileID: profileID, kind: .password))
            let keyText = PrivateKeyInspector.normalize(draft.privateKey).trimmingCharacters(in: .whitespacesAndNewlines)
            if !keyText.isEmpty {
                try secrets.set(Data(keyText.utf8), for: SecretAccount(profileID: profileID, kind: .privateKey))
                if case .openSSH(let header) = PrivateKeyInspector.inspect(keyText), header.isEncrypted {
                    try secrets.set(Data(draft.passphrase.utf8), for: SecretAccount(profileID: profileID, kind: .passphrase))
                } else {
                    try secrets.remove(SecretAccount(profileID: profileID, kind: .passphrase))
                }
            } else if !draft.passphrase.isEmpty {
                try secrets.set(Data(draft.passphrase.utf8), for: SecretAccount(profileID: profileID, kind: .passphrase))
            }
        }
        _ = previous
    }

    private func snapshotSecrets(profileID: UUID, secrets: any SecretStoring) throws -> [SecretKind: Data] {
        var snapshot: [SecretKind: Data] = [:]
        for kind in [SecretKind.password, .privateKey, .passphrase] {
            if let data = try secrets.data(for: SecretAccount(profileID: profileID, kind: kind)) {
                snapshot[kind] = data
            }
        }
        return snapshot
    }

    private func restoreSecrets(_ snapshot: [SecretKind: Data], profileID: UUID, secrets: any SecretStoring) throws {
        try secrets.removeAll(profileID: profileID)
        for (kind, data) in snapshot {
            try secrets.set(data, for: SecretAccount(profileID: profileID, kind: kind))
        }
    }

    private func persist() throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try BerthJSON.makeEncoder().encode(Snapshot(version: 1, profiles: profiles))
        try data.write(to: fileURL, options: .atomic)
    }

    private struct Snapshot: Codable {
        var version: Int
        var profiles: [HostProfile]
    }
}
