import BerthCore
import SwiftUI

struct HostListView: View {
    @Environment(AppModel.self) private var app
    @Binding var selection: UUID?
    var activeSession: SessionModel?
    var onNew: () -> Void
    var onEdit: (HostProfile) -> Void
    var onSettings: () -> Void

    @State private var query = ""
    @State private var pendingDelete: HostProfile?

    var body: some View {
        List(selection: $selection) {
            if filtered.isEmpty, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ForEach(filtered) { profile in
                    row(profile)
                        .tag(profile.id)
                        .contextMenu {
                            Button("Connect", systemImage: "terminal") { selection = profile.id }
                            Button("Edit", systemImage: "pencil") { onEdit(profile) }
                            Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(profile) }
                            Divider()
                            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = profile }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                pendingDelete = profile
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button("Edit", systemImage: "pencil") { onEdit(profile) }
                                .tint(.indigo)
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $query, prompt: "Hosts")
        .navigationTitle("Berth")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Host", systemImage: "plus", action: onNew)
                    .accessibilityLabel("New Host")
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gearshape", action: onSettings)
                .accessibilityLabel("Settings")
            }
        }
        .confirmationDialog(
            "Delete \(pendingDelete?.title ?? "host")?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Host", role: .destructive) {
                if let pendingDelete {
                    delete(pendingDelete)
                }
            }
            Button("Cancel", role: .cancel) { self.pendingDelete = nil }
        } message: {
            Text("The saved password or private key is removed from the Keychain.")
        }
        .overlay {
            if app.isReady && app.hosts.isEmpty && query.isEmpty {
                EmptyHostsView(onNew: onNew)
            }
        }
    }

    private var filtered: [HostProfile] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return app.hosts }
        return app.hosts.filter { profile in
            profile.title.localizedCaseInsensitiveContains(needle)
                || profile.hostname.localizedCaseInsensitiveContains(needle)
                || profile.username.localizedCaseInsensitiveContains(needle)
        }
    }

    private func row(_ profile: HostProfile) -> some View {
        HStack(spacing: 12) {
            HostMonogram(
                title: profile.title,
                hostname: profile.hostname,
                connected: activeSession?.profile.id == profile.id && activeSession?.isConnected == true
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.title)
                    .font(.body.weight(.semibold))
                Text(profile.endpointDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Image(systemName: profile.authentication == .privateKey ? "key.fill" : "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(profile.authentication == .privateKey ? "Private key" : "Password")
                if let last = profile.lastConnectedAt {
                    Text(last, format: .relative(presentation: .named))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func delete(_ profile: HostProfile) {
        if selection == profile.id {
            selection = nil
        }
        Task {
            try? await app.delete(id: profile.id)
        }
        pendingDelete = nil
    }

    private func duplicate(_ profile: HostProfile) {
        Task {
            if let copy = try? await app.duplicate(id: profile.id) {
                selection = copy.id
            }
        }
    }
}

struct EmptyHostsView: View {
    var onNew: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(BerthChrome.accent)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("No hosts yet")
                    .font(.title3.weight(.semibold))
                Text("Add a server to open a shell. Passwords and keys stay in the Keychain.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
            }
            Button("Add Host", action: onNew)
                .buttonStyle(.borderedProminent)
                .tint(BerthChrome.accent)
        }
        .padding(24)
    }
}
