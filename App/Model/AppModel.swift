import BerthCore
import BerthSSH
import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    private let profileStore: ProfileStore?
    private let knownHosts: KnownHostStore?
    private let preferenceStore: PreferenceStore?
    let secrets: any SecretStoring

    private(set) var hosts: [HostProfile] = []
    private(set) var trustedHostKeys: [HostKeyRecord] = []
    var preferences = TerminalPreferences.default
    private(set) var loadError: String?
    private(set) var isReady = false

    init(
        directory: URL?,
        secrets: any SecretStoring,
        loadError: String? = nil
    ) {
        self.secrets = secrets
        if let directory {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let loadedProfiles = try ProfileStore(fileURL: directory.appendingPathComponent("profiles.json"))
                let loadedHosts = try KnownHostStore(fileURL: directory.appendingPathComponent("known-hosts.json"))
                let loadedPreferences = try PreferenceStore(fileURL: directory.appendingPathComponent("preferences.json"))
                profileStore = loadedProfiles
                knownHosts = loadedHosts
                preferenceStore = loadedPreferences
            } catch {
                profileStore = nil
                knownHosts = nil
                preferenceStore = nil
                self.loadError = error.localizedDescription
            }
        } else {
            profileStore = nil
            knownHosts = nil
            preferenceStore = nil
            self.loadError = loadError ?? "Berth could not find a place to store hosts."
        }
    }

    static func live() -> AppModel {
        let directory = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("Berth", isDirectory: true)
        return AppModel(directory: directory, secrets: KeychainSecretStore())
    }

    func bootstrap() async {
        guard let profileStore, let preferenceStore else {
            isReady = false
            return
        }
        hosts = await profileStore.all()
        preferences = await preferenceStore.load()
        await refreshTrustedHostKeys()
        loadError = nil
        isReady = true
    }

    func flags(for profile: HostProfile) async -> SecretFlags {
        guard let profileStore else {
            return SecretFlags(hasPassword: false, hasPrivateKey: false, hasPassphrase: false)
        }
        return (try? await profileStore.secretFlags(for: profile, secrets: secrets))
            ?? SecretFlags(hasPassword: false, hasPrivateKey: false, hasPassphrase: false)
    }

    @discardableResult
    func save(draft: ProfileDraft, existingID: UUID?) async throws -> HostProfile {
        guard let profileStore else { throw ProfileSaveError.missing }
        let saved = try await profileStore.save(draft: draft, existingID: existingID, secrets: secrets)
        hosts = await profileStore.all()
        return saved
    }

    func delete(id: UUID) async throws {
        guard let profileStore else { throw ProfileSaveError.missing }
        let doomed = await profileStore.profile(id: id)
        try await profileStore.delete(id: id, secrets: secrets)
        hosts = await profileStore.all()
        if let doomed {
            await forgetHostKeysIfUnused(hostname: doomed.hostname, port: doomed.port)
        }
    }

    @discardableResult
    func duplicate(id: UUID) async throws -> HostProfile {
        guard let profileStore else { throw ProfileSaveError.missing }
        let copy = try await profileStore.duplicate(id: id, secrets: secrets)
        hosts = await profileStore.all()
        return copy
    }

    func markConnected(id: UUID, at date: Date) async {
        guard let profileStore else { return }
        try? await profileStore.markConnected(id: id, at: date)
        hosts = await profileStore.all()
    }

    func forgetHostKey(_ record: HostKeyRecord) async {
        guard let knownHosts else { return }
        try? await knownHosts.remove(id: record.id)
        await refreshTrustedHostKeys()
    }

    func refreshTrustedHostKeys() async {
        trustedHostKeys = await knownHosts?.all() ?? []
    }

    func updatePreferences(_ value: TerminalPreferences) async {
        let clamped = value.clamped()
        preferences = clamped
        try? await preferenceStore?.save(clamped)
    }

    func makeSession(for profile: HostProfile) -> SessionModel? {
        guard let knownHosts, let profileStore else { return nil }
        let secrets = self.secrets
        let director = SessionDirector(transport: CitadelTransport(), knownHosts: knownHosts)
        return SessionModel(
            profile: profile,
            director: director,
            preferences: { [weak self] in
                self?.preferences ?? .default
            },
            loadProfile: {
                await profileStore.profile(id: profile.id) ?? profile
            },
            loadCredential: {
                let current = await profileStore.profile(id: profile.id) ?? profile
                return try await profileStore.credential(for: current, secrets: secrets)
            },
            onConnected: { [weak self] date in
                await self?.markConnected(id: profile.id, at: date)
                await self?.refreshTrustedHostKeys()
            }
        )
    }

    private func forgetHostKeysIfUnused(hostname: String, port: Int) async {
        let stillUsed = hosts.contains { $0.hostname == hostname && $0.port == port }
        guard !stillUsed, let knownHosts else { return }
        try? await knownHosts.remove(hostname: hostname, port: port)
        await refreshTrustedHostKeys()
    }
}
