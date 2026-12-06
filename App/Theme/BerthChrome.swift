import BerthCore
import SwiftUI
import UIKit

enum BerthChrome {
    static let accent = Color("AccentColor")

    static func tint(for hostname: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.12, green: 0.55, blue: 0.52),
            Color(red: 0.72, green: 0.45, blue: 0.20),
            Color(red: 0.28, green: 0.45, blue: 0.62),
            Color(red: 0.36, green: 0.48, blue: 0.32),
            Color(red: 0.55, green: 0.36, blue: 0.48),
        ]
        let hash = hostname.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }
        return palette[abs(hash) % palette.count]
    }
}

extension RGB {
    var color: Color {
        Color(red: red, green: green, blue: blue)
    }

    var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: 1)
    }
}

struct HostMonogram: View {
    var title: String
    var hostname: String
    var connected: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Text(initial)
                .font(.headline.weight(.semibold))
                .foregroundStyle(BerthChrome.tint(for: hostname))
                .frame(width: 44, height: 44)
                .background(BerthChrome.tint(for: hostname).opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if connected {
                Circle()
                    .fill(Color.green)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                    .offset(x: 2, y: 2)
            }
        }
        .accessibilityHidden(true)
    }

    private var initial: String {
        let source = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(source.first ?? "#").uppercased()
    }
}

struct StatusPill: View {
    var phase: SessionPhase
    var now: Date

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.thinMaterial, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var color: Color {
        switch phase {
        case .connected:
            return .green
        case .connecting, .disconnecting, .awaitingHostTrust:
            return .orange
        case .failed:
            return .red
        case .idle:
            return .secondary
        }
    }

    private var label: String {
        switch phase {
        case .idle:
            return "Disconnected"
        case .connecting:
            return "Connecting"
        case .awaitingHostTrust:
            return "Verify host"
        case .connected(let session):
            let elapsed = max(0, now.timeIntervalSince(session.startedAt))
            return "Connected \(Self.clock.string(from: elapsed) ?? "0:00")"
        case .disconnecting:
            return "Disconnecting"
        case .failed:
            return "Not connected"
        }
    }

    private static let clock: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.zeroFormattingBehavior = .pad
        return formatter
    }()
}
