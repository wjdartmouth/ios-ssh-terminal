import BerthCore
import SwiftTerm
import SwiftUI
import UIKit

struct TerminalHostView: UIViewRepresentable {
    var theme: TerminalTheme
    var fontSize: Double
    var scrollback: Int
    var cursorBlink: Bool
    var allowRemoteClipboardWrite: Bool
    var bellEnabled: Bool
    var onSend: (ArraySlice<UInt8>) -> Void
    var onResize: (Int, Int, Int, Int) -> Void
    var onTitle: (String) -> Void
    var onBind: (TerminalView) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onSend: onSend,
            onResize: onResize,
            onTitle: onTitle,
            allowRemoteClipboardWrite: allowRemoteClipboardWrite,
            bellEnabled: bellEnabled
        )
    }

    func makeUIView(context: Context) -> TerminalView {
        var options = TerminalOptions.default
        options.scrollback = scrollback
        options.termName = "xterm-256color"
        options.cursorStyle = cursorBlink ? .blinkBlock : .steadyBlock
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let view = TerminalView(frame: .zero, font: font, options: options)
        view.terminalDelegate = context.coordinator
        view.copyOnSelect = .clipboard
        view.optionAsMetaKey = true
        view.allowMouseReporting = true
        apply(theme, fontSize: fontSize, scrollback: scrollback, to: view)
        context.coordinator.onBind = onBind
        onBind(view)
        return view
    }

    func updateUIView(_ uiView: TerminalView, context: Context) {
        context.coordinator.onSend = onSend
        context.coordinator.onResize = onResize
        context.coordinator.onTitle = onTitle
        context.coordinator.onBind = onBind
        context.coordinator.allowRemoteClipboardWrite = allowRemoteClipboardWrite
        context.coordinator.bellEnabled = bellEnabled
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if uiView.font.pointSize != font.pointSize {
            uiView.font = font
        }
        if context.coordinator.appliedThemeID != theme.id {
            apply(theme, fontSize: fontSize, scrollback: scrollback, to: uiView)
            context.coordinator.appliedThemeID = theme.id
        }
        if context.coordinator.appliedScrollback != scrollback {
            uiView.changeScrollback(scrollback)
            context.coordinator.appliedScrollback = scrollback
        }
        let blink: CursorStyle = cursorBlink ? .blinkBlock : .steadyBlock
        if context.coordinator.appliedCursorBlink != cursorBlink {
            uiView.setCursorStyle(blink)
            context.coordinator.appliedCursorBlink = cursorBlink
        }
    }

    private func apply(_ theme: TerminalTheme, fontSize: Double, scrollback: Int, to view: TerminalView) {
        view.nativeBackgroundColor = theme.background.uiColor
        view.nativeForegroundColor = theme.foreground.uiColor
        view.caretColor = theme.cursor.uiColor
        view.selectedTextBackgroundColor = theme.selection.uiColor
        view.backgroundColor = theme.background.uiColor
        view.installColors(theme.ansi.map { color in
            SwiftTerm.Color(
                red8: UInt16((color.red * 255).rounded()),
                green8: UInt16((color.green * 255).rounded()),
                blue8: UInt16((color.blue * 255).rounded())
            )
        })
        _ = fontSize
        _ = scrollback
    }

    @MainActor
    final class Coordinator: NSObject, TerminalViewDelegate {
        var onSend: (ArraySlice<UInt8>) -> Void
        var onResize: (Int, Int, Int, Int) -> Void
        var onTitle: (String) -> Void
        var onBind: ((TerminalView) -> Void)?
        var allowRemoteClipboardWrite: Bool
        var bellEnabled: Bool
        var appliedThemeID: String?
        var appliedScrollback: Int?
        var appliedCursorBlink: Bool?

        init(
            onSend: @escaping (ArraySlice<UInt8>) -> Void,
            onResize: @escaping (Int, Int, Int, Int) -> Void,
            onTitle: @escaping (String) -> Void,
            allowRemoteClipboardWrite: Bool,
            bellEnabled: Bool
        ) {
            self.onSend = onSend
            self.onResize = onResize
            self.onTitle = onTitle
            self.allowRemoteClipboardWrite = allowRemoteClipboardWrite
            self.bellEnabled = bellEnabled
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            guard newCols >= 2, newRows >= 1 else { return }
            let scale = source.window?.windowScene?.screen.scale ?? source.traitCollection.displayScale
            let width = Int((source.bounds.width * max(scale, 1)).rounded())
            let height = Int((source.bounds.height * max(scale, 1)).rounded())
            onResize(newCols, newRows, width, height)
        }

        func setTerminalTitle(source: TerminalView, title: String) {
            onTitle(title)
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            onSend(data)
        }

        func scrolled(source: TerminalView, position: Double) {}

        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

        func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
            let raw = request.link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard
                let url = URL(string: raw),
                let scheme = url.scheme?.lowercased(),
                ["https", "http", "mailto"].contains(scheme)
            else { return }
            UIApplication.shared.open(url)
        }

        func clipboardCopy(source: TerminalView, content: Data) {
            guard allowRemoteClipboardWrite else { return }
            UIPasteboard.general.string = String(data: content, encoding: .utf8)
        }

        func clipboardRead(source: TerminalView) -> Data? {
            nil
        }

        func bell(source: TerminalView) {
            guard bellEnabled else { return }
            source.playDefaultBell()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}
