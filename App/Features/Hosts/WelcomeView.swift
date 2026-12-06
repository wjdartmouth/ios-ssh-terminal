import SwiftUI

struct WelcomeView: View {
    var onNew: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(BerthChrome.accent.opacity(0.14))
                    .frame(width: 108, height: 108)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(BerthChrome.accent)
            }
            .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Dock a shell")
                    .font(.largeTitle.weight(.semibold))
                Text("Choose a host, or add one. Berth keeps the session in this window and asks before it trusts a new server key.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            Button("New Host", systemImage: "plus", action: onNew)
                .buttonStyle(.borderedProminent)
                .tint(BerthChrome.accent)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }
}
