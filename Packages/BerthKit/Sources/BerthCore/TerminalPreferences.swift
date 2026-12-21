import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct RGB: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init(hex: UInt32) {
        red = Double((hex >> 16) & 0xff) / 255
        green = Double((hex >> 8) & 0xff) / 255
        blue = Double(hex & 0xff) / 255
    }

    /// Relative luminance, 0...1, using the sRGB approximation.
    public var luminance: Double {
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    public static func contrast(_ lhs: RGB, _ rhs: RGB) -> Double {
        let lighter = max(lhs.luminance, rhs.luminance)
        let darker = min(lhs.luminance, rhs.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

public struct TerminalTheme: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var background: RGB
    public var foreground: RGB
    public var cursor: RGB
    public var selection: RGB
    public var ansi: [RGB]

    public init(
        id: String,
        name: String,
        background: RGB,
        foreground: RGB,
        cursor: RGB,
        selection: RGB,
        ansi: [RGB]
    ) {
        self.id = id
        self.name = name
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.selection = selection
        self.ansi = ansi
    }

    public static let all: [TerminalTheme] = [.night, .harbor, .amber, .paper]

    public static func named(_ id: String) -> TerminalTheme {
        all.first { $0.id == id } ?? .night
    }

    public static let night = TerminalTheme(
        id: "night",
        name: "Night Berth",
        background: RGB(hex: 0x0E1419),
        foreground: RGB(hex: 0xD7E0E6),
        cursor: RGB(hex: 0xE8B86D),
        selection: RGB(hex: 0x1E3A3A),
        ansi: palette(
            0x1C242B, 0xE06C75, 0x98C379, 0xE5C07B,
            0x61AFEF, 0xC678DD, 0x56B6C2, 0xD7E0E6,
            0x5C6770, 0xFF7A84, 0xB5E890, 0xF5D38A,
            0x7AC3FF, 0xE091F5, 0x7CE0D0, 0xFFFFFF
        )
    )

    public static let harbor = TerminalTheme(
        id: "harbor",
        name: "Harbor",
        background: RGB(hex: 0x102428),
        foreground: RGB(hex: 0xD6E4E2),
        cursor: RGB(hex: 0x5EEAD4),
        selection: RGB(hex: 0x1A3C40),
        ansi: palette(
            0x14282C, 0xF07178, 0x7FD1AE, 0xF2C97D,
            0x7EB6FF, 0xD4A5FF, 0x5EEAD4, 0xD6E4E2,
            0x5E7578, 0xFF8B90, 0xA8E8C8, 0xFFE0A3,
            0xA9CEFF, 0xE4C2FF, 0x9FF3E6, 0xF4FFFD
        )
    )

    public static let amber = TerminalTheme(
        id: "amber",
        name: "Amber",
        background: RGB(hex: 0x140E07),
        foreground: RGB(hex: 0xF2C48D),
        cursor: RGB(hex: 0xFFB25B),
        selection: RGB(hex: 0x3A2814),
        ansi: palette(
            0x2A1C10, 0xE07050, 0xC6B15A, 0xE8B86D,
            0xD4925A, 0xE09A6A, 0xC8A15A, 0xF2C48D,
            0x6B5134, 0xFF8A6A, 0xE4D07A, 0xFFD08A,
            0xF0B070, 0xF0B090, 0xE8C878, 0xFFF1D6
        )
    )

    public static let paper = TerminalTheme(
        id: "paper",
        name: "Paper",
        background: RGB(hex: 0xF7F4EE),
        foreground: RGB(hex: 0x1C2430),
        cursor: RGB(hex: 0x0F766E),
        selection: RGB(hex: 0xD7E7E4),
        ansi: palette(
            0x1C2430, 0xB42318, 0x087443, 0xB54708,
            0x175CD3, 0x9E165F, 0x0E7490, 0x5C6570,
            0x344054, 0xD92D20, 0x099250, 0xDC6803,
            0x1570EF, 0xC11574, 0x088AB2, 0x1C2430
        )
    )

    private static func palette(
        _ c0: UInt32, _ c1: UInt32, _ c2: UInt32, _ c3: UInt32,
        _ c4: UInt32, _ c5: UInt32, _ c6: UInt32, _ c7: UInt32,
        _ c8: UInt32, _ c9: UInt32, _ c10: UInt32, _ c11: UInt32,
        _ c12: UInt32, _ c13: UInt32, _ c14: UInt32, _ c15: UInt32
    ) -> [RGB] {
        [c0, c1, c2, c3, c4, c5, c6, c7, c8, c9, c10, c11, c12, c13, c14, c15].map(RGB.init(hex:))
    }
}

public struct TerminalPreferences: Codable, Equatable, Sendable {
    public var fontSize: Double
    public var themeID: String
    public var cursorBlink: Bool
    public var keepAliveSeconds: Int
    public var scrollbackLines: Int
    public var allowRemoteClipboardWrite: Bool
    public var bellEnabled: Bool

    public init(
        fontSize: Double,
        themeID: String,
        cursorBlink: Bool,
        keepAliveSeconds: Int,
        scrollbackLines: Int,
        allowRemoteClipboardWrite: Bool,
        bellEnabled: Bool
    ) {
        self.fontSize = fontSize
        self.themeID = themeID
        self.cursorBlink = cursorBlink
        self.keepAliveSeconds = keepAliveSeconds
        self.scrollbackLines = scrollbackLines
        self.allowRemoteClipboardWrite = allowRemoteClipboardWrite
        self.bellEnabled = bellEnabled
    }

    public static let `default` = TerminalPreferences(
        fontSize: 14,
        themeID: TerminalTheme.night.id,
        cursorBlink: true,
        keepAliveSeconds: 30,
        scrollbackLines: 10_000,
        allowRemoteClipboardWrite: false,
        bellEnabled: true
    )

    public func clamped() -> TerminalPreferences {
        var copy = self
        copy.fontSize = min(max(fontSize, 10), 24)
        if !TerminalTheme.all.contains(where: { $0.id == themeID }) {
            copy.themeID = TerminalTheme.night.id
        }
        let allowedKeepAlive = [0, 15, 30, 60, 120]
        if !allowedKeepAlive.contains(keepAliveSeconds) {
            copy.keepAliveSeconds = allowedKeepAlive.min(by: { abs($0 - keepAliveSeconds) < abs($1 - keepAliveSeconds) }) ?? 30
        }
        let allowedScrollback = [2_000, 10_000, 50_000]
        if !allowedScrollback.contains(scrollbackLines) {
            copy.scrollbackLines = 10_000
        }
        return copy
    }

    public var theme: TerminalTheme {
        TerminalTheme.named(themeID)
    }
}

public actor PreferenceStore {
    public nonisolated let fileURL: URL
    private var preferences: TerminalPreferences

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            let snapshot = try BerthJSON.makeDecoder().decode(Snapshot.self, from: data)
            preferences = snapshot.preferences.clamped()
        } else {
            preferences = .default
        }
    }

    public func load() -> TerminalPreferences {
        preferences
    }

    public func save(_ value: TerminalPreferences) throws {
        preferences = value.clamped()
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try BerthJSON.makeEncoder().encode(Snapshot(version: 1, preferences: preferences))
        try data.write(to: fileURL, options: .atomic)
    }

    private struct Snapshot: Codable {
        var version: Int
        var preferences: TerminalPreferences
    }
}
