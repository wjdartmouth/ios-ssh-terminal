import BerthCore
import SwiftUI
import UniformTypeIdentifiers

struct HostEditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var existing: HostProfile?

    @State private var draft = ProfileDraft()
    @State private var issues: [ProfileIssue] = []
    @State private var saveError: String?
    @State private var importing = false
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Display name", text: $draft.displayName, prompt: "Lab")
                    if let message = message(for: .displayName) {
                        issue(message)
                    }
                    field("Host", text: $draft.hostname, prompt: "example.com")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    if let message = message(for: .hostname) {
                        issue(message)
                    }
                    field("Port", text: $draft.port, prompt: "22")
                        .keyboardType(.numberPad)
                    if let message = message(for: .port) {
                        issue(message)
                    }
                    field("User", text: $draft.username, prompt: "ada")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let message = message(for: .username) {
                        issue(message)
                    }
                } header: {
                    Text("Server")
                }

                Section {
                    Picker("Authentication", selection: $draft.authentication) {
                        Text("Password").tag(AuthenticationKind.password)
                        Text("Private Key").tag(AuthenticationKind.privateKey)
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)

                    if draft.authentication == .password {
                        SecureField(draft.hasStoredPassword ? "New password" : "Password", text: $draft.password)
                        if let message = message(for: .password) {
                            issue(message)
                        }
                        Text(draft.hasStoredPassword
                             ? "A password is already in the Keychain. Leave this blank to keep it."
                             : "The password is stored in the iOS Keychain on this device.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        keySection
                    }
                } header: {
                    Text("Authentication")
                }

                Section {
                    Toggle("Allow legacy algorithms", isOn: $draft.allowLegacyAlgorithms)
                    Text("Off by default. Turn this on only for older servers that require SHA-1 key exchange or extra ciphers.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Compatibility")
                }
            }
            .navigationTitle(existing == nil ? "New Host" : "Edit Host")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving" : "Save") { save() }
                        .disabled(isSaving)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText, .item]) { result in
                guard case .success(let url) = result else { return }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    draft.privateKey = text
                    refreshIssues()
                } else {
                    saveError = "That file could not be read as text."
                }
            }
            .alert("Couldn't save", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
            .task {
                guard let existing else { return }
                let flags = await app.flags(for: existing)
                draft = ProfileDraft.make(
                    from: existing,
                    hasStoredPassword: flags.hasPassword,
                    hasStoredPrivateKey: flags.hasPrivateKey,
                    hasStoredPassphrase: flags.hasPassphrase
                )
            }
            .onChange(of: draft) { _, _ in
                refreshIssues()
            }
        }
    }

    private var keySection: some View {
        Group {
            TextEditor(text: $draft.privateKey)
                .font(.system(.footnote, design: .monospaced))
                .frame(minHeight: 140)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityLabel("Private key")
            Button("Import from Files", systemImage: "doc.badge.plus") {
                importing = true
            }
            if let summary = PrivateKeyInspector.inspect(draft.privateKey).summary {
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if draft.hasStoredPrivateKey && draft.privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("A private key is already in the Keychain. Paste a new one only to replace it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let message = message(for: .privateKey) {
                issue(message)
            }
            SecureField("Passphrase", text: $draft.passphrase)
            if let message = message(for: .passphrase) {
                issue(message)
            }
            Text("The key and passphrase stay in the Keychain. Berth accepts OpenSSH Ed25519 and RSA keys, including encrypted ones, plus unencrypted P-256, P-384, and P-521 PKCS#8 keys.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func field(_ title: String, text: Binding<String>, prompt: String) -> some View {
        TextField(title, text: text, prompt: Text(prompt))
    }

    private func issue(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(.red)
            .accessibilityLabel(message)
    }

    private func message(for field: ProfileIssue.Field) -> String? {
        issues.first { $0.field == field }?.message
    }

    private func refreshIssues() {
        issues = ProfileValidator.issues(in: draft)
    }

    private func save() {
        refreshIssues()
        guard issues.isEmpty else { return }
        isSaving = true
        Task {
            do {
                _ = try await app.save(draft: draft, existingID: existing?.id)
                dismiss()
            } catch let error as ProfileSaveError {
                if case .invalid(let issue) = error {
                    issues = [issue]
                } else {
                    saveError = "That host could not be saved."
                }
            } catch {
                saveError = error.localizedDescription
            }
            isSaving = false
        }
    }
}
