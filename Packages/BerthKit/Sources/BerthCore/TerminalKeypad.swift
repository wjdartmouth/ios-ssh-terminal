import Foundation

/// Bytes the terminal should send for keys that the software keyboard does not produce.
public enum TerminalKeypad {
    public enum Arrow: Equatable, Sendable {
        case up, down, right, left
    }

    public enum Key: Equatable, Sendable {
        case escape
        case tab
        case backspace
        case control(Character)
        case arrow(Arrow, applicationCursor: Bool)
        case home
        case end
        case pageUp
        case pageDown
    }

    public static func bytes(for key: Key) -> [UInt8] {
        switch key {
        case .escape:
            return [0x1b]
        case .tab:
            return [0x09]
        case .backspace:
            return [0x7f]
        case .control(let character):
            guard let ascii = character.asciiValue else { return [] }
            let upper = ascii >= 97 && ascii <= 122 ? ascii - 32 : ascii
            guard upper >= 64 && upper <= 95 else { return [] }
            return [upper & 0x1f]
        case .arrow(let arrow, let applicationCursor):
            let letter: UInt8
            switch arrow {
            case .up: letter = UInt8(ascii: "A")
            case .down: letter = UInt8(ascii: "B")
            case .right: letter = UInt8(ascii: "C")
            case .left: letter = UInt8(ascii: "D")
            }
            return [0x1b, applicationCursor ? UInt8(ascii: "O") : UInt8(ascii: "["), letter]
        case .home:
            return [0x1b, UInt8(ascii: "["), UInt8(ascii: "H")]
        case .end:
            return [0x1b, UInt8(ascii: "["), UInt8(ascii: "F")]
        case .pageUp:
            return [0x1b, UInt8(ascii: "["), UInt8(ascii: "5"), UInt8(ascii: "~")]
        case .pageDown:
            return [0x1b, UInt8(ascii: "["), UInt8(ascii: "6"), UInt8(ascii: "~")]
        }
    }
}

public struct TerminalGeometry: Equatable, Sendable {
    public var columns: Int
    public var rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }

    public static func clamped(columns: Int, rows: Int) -> TerminalGeometry {
        TerminalGeometry(
            columns: min(max(columns, 2), 512),
            rows: min(max(rows, 1), 256)
        )
    }
}
