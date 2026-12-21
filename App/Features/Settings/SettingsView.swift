import BerthCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(TerminalTheme.all) { theme in
                                ThemeCard(theme: theme, selected: app.preferences.themeID == theme.id) {
                                    update { $0.themeID = theme.id }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                } header: {
                    Text("Appearance")
                }

                Section {
                    HStack {
                        Text("Font size")
                        Spacer()
                        Text("\(Int(app.preferences.fontSize)) pt")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: Binding(
                            get: { app.preferences.fontSize },
                            set: { size in update { $0.fontSize = size } }
                        ),
                        in: 10...24,
                        step: 1
                    )
                    Toggle("Blinking cursor", isOn: Binding(
                        get: { app.preferences.cursorBlink },
                        set: { value in update { $0.cursorBlink = value } }
                    ))
                    Text("Cursor style applies the next time a terminal opens.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Picker("Keep-alive", selection: Binding(
                        get: { app.preferences.keepAliveSeconds },
                        set: { value in update { $0.keepAliveSeconds = value } }
                    )) {
                        Text("Off").tag(0)
                        Text("15 seconds").tag(15)
                        Text("30 seconds").tag(30)
                        Text("60 seconds").tag(60)
                        Text("2 minutes").tag(120)
                    }
                    Picker("Scrollback", selection: Binding(
                        get: { app.preferences.scrollbackLines },
                        set: { value in update { $0.scrollbackLines = value } }
                    )) {
                        Text("2,000 lines").tag(2_000)
                        Text("10,000 lines").tag(10_000)
                        Text("50,000 lines").tag(50_000)
                    }
                    Text("Keep-alives are SSH window updates, so a silent server does not drop the session. iOS can still suspend Berth after it leaves the foreground.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Connection")
                }

                Section {
                    Toggle("Remote clipboard writes", isOn: Binding(
                        get: { app.preferences.allowRemoteClipboardWrite },
                        set: { value in update { $0.allowRemoteClipboardWrite = value } }
                    ))
                    Toggle("Terminal bell", isOn: Binding(
                        get: { app.preferences.bellEnabled },
                        set: { value in update { $0.bellEnabled = value } }
                    ))
                    Text("Off by default. Programs on the server can ask to set the clipboard with OSC 52. Reads from the server stay denied.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Terminal")
                }

                Section {
                    if app.trustedHostKeys.isEmpty {
                        Text("No trusted servers yet. Berth asks before it stores a fingerprint.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(app.trustedHostKeys) { record in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.port == 22 ? record.hostname : "\(record.hostname):\(record.port)")
                                    .font(.body.weight(.semibold))
                                Text(record.keyType)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                Text(record.fingerprintSHA256)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                            }
                            .swipeActions {
                                Button("Forget", role: .destructive) {
                                    Task { await app.forgetHostKey(record) }
                                }
                            }
                        }
                    }
                    Text("Forget a key if the server was rebuilt. The next connection asks you to trust the fingerprint again.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Trusted servers")
                }

                Section {
                    shortcut("New Host", keys: "⌘N")
                    shortcut("Reconnect", keys: "⌘R")
                    shortcut("Disconnect", keys: "⌘D")
                    shortcut("Clear Scrollback", keys: "⇧⌘K")
                    shortcut("Settings", keys: "⌘,")
                    Text("Ctrl and the arrow keys go to the remote shell. With a hardware keyboard, hold ⌘ to see the shortcut list. The bar above the software keyboard sends Esc, Tab, Ctrl, and arrows.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Keyboard")
                }

                Section {
                    LabeledContent("Version", value: versionText)
                    Text("Berth uses SwiftTerm for the terminal and Citadel with SwiftNIO SSH for the connection. Host keys are remembered after you trust them. Passwords and private keys are kept in the Keychain.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await app.refreshTrustedHostKeys() }
        }
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    private func update(_ change: (inout TerminalPreferences) -> Void) {
        var preferences = app.preferences
        change(&preferences)
        Task { await app.updatePreferences(preferences) }
    }

    private func shortcut(_ name: String, keys: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(keys)
                .font(.body.monospaced())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ThemeCard: View {
    var theme: TerminalTheme
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.background.color)
                    .overlay(alignment: .topLeading) {
                        Text("ada@host ~")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.foreground.color)
                            .padding(8)
                    }
                    .frame(width: 132, height: 72)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? BerthChrome.accent : Color.clear, lineWidth: 2)
                    }
                Text(theme.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
