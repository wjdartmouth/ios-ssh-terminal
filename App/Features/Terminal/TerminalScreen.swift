import BerthCore
import SwiftTerm
import SwiftUI

struct TerminalScreen: View {
    @Environment(AppModel.self) private var app
    var session: SessionModel
    var onEdit: () -> Void

    @State private var now = Date()
    @State private var terminal: TerminalView?

    var body: some View {
        let theme = app.preferences.theme
        VStack(spacing: 0) {
            if case .failed(let failure) = session.phase {
                FailureBanner(failure: failure, onRetry: session.reconnect, onEdit: onEdit)
            }
            TerminalHostView(
                theme: theme,
                fontSize: app.preferences.fontSize,
                scrollback: app.preferences.scrollbackLines,
                cursorBlink: app.preferences.cursorBlink,
                allowRemoteClipboardWrite: app.preferences.allowRemoteClipboardWrite,
                bellEnabled: app.preferences.bellEnabled,
                onSend: { session.send($0) },
                onResize: { columns, rows, width, height in
                    session.resize(columns: columns, rows: rows, pixelWidth: width, pixelHeight: height)
                },
                onTitle: { session.setRemoteTitle($0) },
                onBind: { view in
                    terminal = view
                    bind(view)
                }
            )
        }
        .background(theme.background.color.ignoresSafeArea())
        .navigationTitle(session.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                StatusPill(phase: session.phase, now: now)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Reconnect", systemImage: "arrow.clockwise", action: session.reconnect)
                    .disabled(!session.canReconnect)
                    .accessibilityLabel("Reconnect")
                Menu("Session", systemImage: "ellipsis.circle") {
                    Button("Copy", systemImage: "doc.on.doc", action: session.copySelection)
                    Button("Paste", systemImage: "doc.on.clipboard", action: session.pasteClipboard)
                    Button("Clear Scrollback", systemImage: "eraser", action: session.clearScrollback)
                    Divider()
                    Button("Edit Host", systemImage: "pencil", action: onEdit)
                    Button("Disconnect", systemImage: "xmark.circle", role: .destructive, action: session.disconnect)
                        .disabled(!session.canDisconnect)
                }
            }
        }
        .sheet(isPresented: trustPresented) {
            if case .awaitingHostTrust(let presented) = session.phase {
                HostTrustSheet(
                    profile: session.profile,
                    presented: presented,
                    accept: session.acceptHostKey,
                    reject: session.rejectHostKey
                )
            }
        }
        .task(id: session.connectionEpoch) {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onAppear { session.focusTerminal() }
    }

    private var trustPresented: Binding<Bool> {
        Binding(
            get: {
                if case .awaitingHostTrust = session.phase { return true }
                return false
            },
            set: { isPresented in
                if !isPresented, case .awaitingHostTrust = session.phase {
                    session.rejectHostKey()
                }
            }
        )
    }

    private func bind(_ view: TerminalView) {
        session.attachTerminal(
            feed: { data in
                view.feed(byteArray: ArraySlice(data))
            },
            reset: { view.softReset() },
            copy: { view.copy(nil) },
            paste: { view.paste(nil) },
            clear: { view.clearScrollback() },
            focus: {
                view.becomeFirstResponder()
            }
        )
    }
}

struct FailureBanner: View {
    var failure: SessionFailure
    var onRetry: () -> Void
    var onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(failure.title)
                .font(.subheadline.weight(.semibold))
            Text(failure.message)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if failure.recovery == .retry {
                    Button("Reconnect", action: onRetry)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                if failure.recovery == .editCredentials {
                    Button("Edit Host", action: onEdit)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.12))
        .accessibilityElement(children: .combine)
    }
}
