import BerthCore
import SwiftUI

struct HostTrustSheet: View {
    var profile: HostProfile
    var presented: PresentedHostKey
    var accept: () -> Void
    var reject: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    fingerprintBlock(
                        title: mismatch == nil ? "Server key" : "New key",
                        record: presented.record,
                        emphasize: mismatch != nil
                    )
                    if let stored = mismatch {
                        fingerprintBlock(title: "Previously trusted key", record: stored, emphasize: false)
                    }
                    Text("Trust this key only if the fingerprint matches the one published by the server. A change can mean the server was rebuilt, or that someone is intercepting the connection.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(mismatch == nil ? "Trust this server?" : "Host key changed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Don't Trust", role: .cancel, action: reject)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mismatch == nil ? "Trust and Connect" : "Trust New Key", action: accept)
                        .fontWeight(.semibold)
                }
            }
        }
        .interactiveDismissDisabled()
        .presentationDetents([.medium, .large])
    }

    private var mismatch: HostKeyRecord? {
        if case .mismatch(let stored, _) = presented.decision {
            return stored
        }
        return nil
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: mismatch == nil ? "lock.shield" : "exclamationmark.shield")
                .font(.title2)
                .foregroundStyle(mismatch == nil ? BerthChrome.accent : Color.orange)
                .frame(width: 44, height: 44)
                .background((mismatch == nil ? BerthChrome.accent : Color.orange).opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.endpointDescription)
                    .font(.headline)
                Text(mismatch == nil
                     ? "Berth has not seen this server key before."
                     : "This is not the key Berth trusted last time.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func fingerprintBlock(title: String, record: HostKeyRecord, emphasize: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(record.keyType)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            Text(grouped(record.fingerprintSHA256))
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(emphasize ? Color.orange.opacity(0.12) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityElement(children: .combine)
    }

    private func grouped(_ fingerprint: String) -> String {
        let parts = fingerprint.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return fingerprint }
        var groups: [String] = []
        var current = ""
        for character in parts[1] {
            current.append(character)
            if current.count == 4 {
                groups.append(current)
                current = ""
            }
        }
        if !current.isEmpty { groups.append(current) }
        return "SHA256:\n" + groups.joined(separator: " ")
    }
}
