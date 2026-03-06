import Foundation

// MARK: - VT100 Terminal Emulator
// The core terminal emulation engine from Post 33.
// Parses VT100/ANSI escape sequences and maintains a character grid.

/// A single character cell in the terminal grid.
public struct TerminalCell: Sendable, Equatable {
    public var character: Character
    public var foregroundColor: TerminalColor
    public var backgroundColor: TerminalColor
    public var attributes: CellAttributes

    public static let blank = TerminalCell(
        character: " ",
        foregroundColor: .default,
        backgroundColor: .default,
        attributes: []
    )
}

/// Terminal color — supports the standard 16 colors, 256-color, and 24-bit RGB.
public enum TerminalColor: Sendable, Equatable {
    case `default`
    case standard(UInt8)      // 0-15: standard + bright colors
    case palette(UInt8)       // 16-255: 256-color palette
    case rgb(UInt8, UInt8, UInt8) // 24-bit true color
}

/// Character rendering attributes.
public struct CellAttributes: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let bold       = CellAttributes(rawValue: 1 << 0)
    public static let italic     = CellAttributes(rawValue: 1 << 1)
    public static let underline  = CellAttributes(rawValue: 1 << 2)
    public static let blink      = CellAttributes(rawValue: 1 << 3)
    public static let inverse    = CellAttributes(rawValue: 1 << 4)
    public static let strikethrough = CellAttributes(rawValue: 1 << 5)
}

/// Parser state for the VT100 escape sequence state machine.
private enum ParserState {
    case ground
    case escape
    case csi         // Control Sequence Introducer (ESC [)
    case osc         // Operating System Command (ESC ])
    case charset     // Character set designation
}

/// VT100-compatible terminal emulator.
/// Maintains a character grid and processes incoming byte streams.
public final class TerminalEmulator {
    public let columns: Int
    public let rows: Int
    public private(set) var buffer: [[TerminalCell]]
    public private(set) var cursorRow: Int = 0
    public private(set) var cursorCol: Int = 0
    public private(set) var scrollbackBuffer: [[TerminalCell]] = []

    private var parserState: ParserState = .ground
    private var csiParams: [Int] = []
    private var csiIntermediate: String = ""
    private var currentAttributes: CellAttributes = []
    private var currentForeground: TerminalColor = .default
    private var currentBackground: TerminalColor = .default
    private var scrollRegionTop: Int = 0
    private var scrollRegionBottom: Int
    private var savedCursorRow: Int = 0
    private var savedCursorCol: Int = 0
    private let maxScrollback: Int

    public init(columns: Int = 80, rows: Int = 24, maxScrollback: Int = 10000) {
        self.columns = columns
        self.rows = rows
        self.maxScrollback = maxScrollback
        self.scrollRegionBottom = rows - 1
        self.buffer = Array(
            repeating: Array(repeating: TerminalCell.blank, count: columns),
            count: rows
        )
    }

    /// Processes a stream of bytes from the SSH channel.
    public func process(_ data: Data) {
        for byte in data {
            processByte(byte)
        }
    }

    /// Processes a single byte through the VT100 state machine.
    private func processByte(_ byte: UInt8) {
        switch parserState {
        case .ground:
            handleGroundState(byte)
        case .escape:
            handleEscapeState(byte)
        case .csi:
            handleCSIState(byte)
        case .osc:
            handleOSCState(byte)
        case .charset:
            parserState = .ground // Consume charset designation byte
        }
    }

    // MARK: - Ground State

    private func handleGroundState(_ byte: UInt8) {
        switch byte {
        case 0x1B: // ESC
            parserState = .escape
        case 0x08: // BS (Backspace)
            cursorCol = max(0, cursorCol - 1)
        case 0x09: // HT (Tab)
            cursorCol = min(columns - 1, (cursorCol / 8 + 1) * 8)
        case 0x0A, 0x0B, 0x0C: // LF, VT, FF
            lineFeed()
        case 0x0D: // CR
            cursorCol = 0
        case 0x07: // BEL
            break // Bell — notify UI layer
        case 0x20...0x7E: // Printable ASCII
            writeCharacter(Character(UnicodeScalar(byte)))
        default:
            if byte >= 0xC0 { // Start of UTF-8 multibyte — simplified handling
                writeCharacter("?")
            }
        }
    }

    // MARK: - Escape State

    private func handleEscapeState(_ byte: UInt8) {
        switch byte {
        case 0x5B: // [ -> CSI
            parserState = .csi
            csiParams = []
            csiIntermediate = ""
        case 0x5D: // ] -> OSC
            parserState = .osc
        case 0x28, 0x29: // ( or ) -> charset designation
            parserState = .charset
        case 0x37: // 7 -> Save cursor (DECSC)
            savedCursorRow = cursorRow
            savedCursorCol = cursorCol
            parserState = .ground
        case 0x38: // 8 -> Restore cursor (DECRC)
            cursorRow = savedCursorRow
            cursorCol = savedCursorCol
            parserState = .ground
        case 0x44: // D -> Index (move cursor down, scroll if needed)
            lineFeed()
            parserState = .ground
        case 0x4D: // M -> Reverse Index (move cursor up, scroll if needed)
            reverseLineFeed()
            parserState = .ground
        case 0x63: // c -> Full Reset (RIS)
            reset()
            parserState = .ground
        default:
            parserState = .ground
        }
    }

    // MARK: - CSI State

    private func handleCSIState(_ byte: UInt8) {
        switch byte {
        case 0x30...0x39: // Digit
            let digit = Int(byte - 0x30)
            if csiParams.isEmpty { csiParams.append(digit) }
            else { csiParams[csiParams.count - 1] = csiParams.last! * 10 + digit }
        case 0x3B: // ; separator
            csiParams.append(0)
        case 0x20...0x2F: // Intermediate bytes
            csiIntermediate.append(Character(UnicodeScalar(byte)))
        default:
            executeCSI(finalByte: byte)
            parserState = .ground
        }
    }

    private func executeCSI(finalByte: UInt8) {
        let p1 = csiParams.first ?? 0

        switch finalByte {
        case 0x41: // A: Cursor Up
            cursorRow = max(scrollRegionTop, cursorRow - max(1, p1))
        case 0x42: // B: Cursor Down
            cursorRow = min(scrollRegionBottom, cursorRow + max(1, p1))
        case 0x43: // C: Cursor Forward
            cursorCol = min(columns - 1, cursorCol + max(1, p1))
        case 0x44: // D: Cursor Backward
            cursorCol = max(0, cursorCol - max(1, p1))
        case 0x48, 0x66: // H, f: Cursor Position
            let row = max(1, csiParams.count > 0 ? csiParams[0] : 1) - 1
            let col = max(1, csiParams.count > 1 ? csiParams[1] : 1) - 1
            cursorRow = min(rows - 1, row)
            cursorCol = min(columns - 1, col)
        case 0x4A: // J: Erase in Display
            eraseInDisplay(mode: p1)
        case 0x4B: // K: Erase in Line
            eraseInLine(mode: p1)
        case 0x4C: // L: Insert Lines
            insertLines(count: max(1, p1))
        case 0x4D: // M: Delete Lines
            deleteLines(count: max(1, p1))
        case 0x6D: // m: SGR (Select Graphic Rendition)
            handleSGR()
        case 0x72: // r: Set Scroll Region (DECSTBM)
            let top = max(1, csiParams.count > 0 ? csiParams[0] : 1) - 1
            let bottom = (csiParams.count > 1 ? csiParams[1] : rows) - 1
            scrollRegionTop = max(0, min(top, rows - 1))
            scrollRegionBottom = max(scrollRegionTop, min(bottom, rows - 1))
            cursorRow = scrollRegionTop
            cursorCol = 0
        default:
            break
        }
    }

    // MARK: - SGR (Color/Attribute Handling)

    private func handleSGR() {
        if csiParams.isEmpty { csiParams = [0] }
        var i = 0
        while i < csiParams.count {
            let code = csiParams[i]
            switch code {
            case 0: // Reset
                currentAttributes = []
                currentForeground = .default
                currentBackground = .default
            case 1: currentAttributes.insert(.bold)
            case 3: currentAttributes.insert(.italic)
            case 4: currentAttributes.insert(.underline)
            case 5: currentAttributes.insert(.blink)
            case 7: currentAttributes.insert(.inverse)
            case 9: currentAttributes.insert(.strikethrough)
            case 22: currentAttributes.remove(.bold)
            case 23: currentAttributes.remove(.italic)
            case 24: currentAttributes.remove(.underline)
            case 27: currentAttributes.remove(.inverse)
            case 30...37: currentForeground = .standard(UInt8(code - 30))
            case 38: // Extended foreground
                if i + 1 < csiParams.count {
                    if csiParams[i + 1] == 5, i + 2 < csiParams.count {
                        currentForeground = .palette(UInt8(csiParams[i + 2]))
                        i += 2
                    } else if csiParams[i + 1] == 2, i + 4 < csiParams.count {
                        currentForeground = .rgb(
                            UInt8(csiParams[i + 2]),
                            UInt8(csiParams[i + 3]),
                            UInt8(csiParams[i + 4])
                        )
                        i += 4
                    }
                }
            case 39: currentForeground = .default
            case 40...47: currentBackground = .standard(UInt8(code - 40))
            case 48: // Extended background
                if i + 1 < csiParams.count {
                    if csiParams[i + 1] == 5, i + 2 < csiParams.count {
                        currentBackground = .palette(UInt8(csiParams[i + 2]))
                        i += 2
                    } else if csiParams[i + 1] == 2, i + 4 < csiParams.count {
                        currentBackground = .rgb(
                            UInt8(csiParams[i + 2]),
                            UInt8(csiParams[i + 3]),
                            UInt8(csiParams[i + 4])
                        )
                        i += 4
                    }
                }
            case 49: currentBackground = .default
            case 90...97: currentForeground = .standard(UInt8(code - 90 + 8))
            case 100...107: currentBackground = .standard(UInt8(code - 100 + 8))
            default: break
            }
            i += 1
        }
    }

    // MARK: - OSC State

    private func handleOSCState(_ byte: UInt8) {
        // OSC sequences end with BEL (0x07) or ST (ESC \)
        if byte == 0x07 {
            parserState = .ground
        }
    }

    // MARK: - Grid Operations

    private func writeCharacter(_ char: Character) {
        guard cursorRow >= 0, cursorRow < rows, cursorCol >= 0 else { return }
        if cursorCol >= columns {
            cursorCol = 0
            lineFeed()
        }
        buffer[cursorRow][cursorCol] = TerminalCell(
            character: char,
            foregroundColor: currentForeground,
            backgroundColor: currentBackground,
            attributes: currentAttributes
        )
        cursorCol += 1
    }

    private func lineFeed() {
        if cursorRow == scrollRegionBottom {
            scrollUp()
        } else if cursorRow < rows - 1 {
            cursorRow += 1
        }
    }

    private func reverseLineFeed() {
        if cursorRow == scrollRegionTop {
            scrollDown()
        } else if cursorRow > 0 {
            cursorRow -= 1
        }
    }

    private func scrollUp() {
        let removedLine = buffer[scrollRegionTop]
        if scrollRegionTop == 0 {
            scrollbackBuffer.append(removedLine)
            if scrollbackBuffer.count > maxScrollback {
                scrollbackBuffer.removeFirst()
            }
        }
        for row in scrollRegionTop..<scrollRegionBottom {
            buffer[row] = buffer[row + 1]
        }
        buffer[scrollRegionBottom] = Array(repeating: .blank, count: columns)
    }

    private func scrollDown() {
        for row in stride(from: scrollRegionBottom, to: scrollRegionTop, by: -1) {
            buffer[row] = buffer[row - 1]
        }
        buffer[scrollRegionTop] = Array(repeating: .blank, count: columns)
    }

    private func eraseInDisplay(mode: Int) {
        switch mode {
        case 0: // Erase from cursor to end
            eraseInLine(mode: 0)
            for row in (cursorRow + 1)..<rows {
                buffer[row] = Array(repeating: .blank, count: columns)
            }
        case 1: // Erase from start to cursor
            for row in 0..<cursorRow {
                buffer[row] = Array(repeating: .blank, count: columns)
            }
            for col in 0...cursorCol where col < columns {
                buffer[cursorRow][col] = .blank
            }
        case 2, 3: // Erase entire display
            buffer = Array(repeating: Array(repeating: .blank, count: columns), count: rows)
        default: break
        }
    }

    private func eraseInLine(mode: Int) {
        switch mode {
        case 0: // Erase from cursor to end of line
            for col in cursorCol..<columns {
                buffer[cursorRow][col] = .blank
            }
        case 1: // Erase from start to cursor
            for col in 0...min(cursorCol, columns - 1) {
                buffer[cursorRow][col] = .blank
            }
        case 2: // Erase entire line
            buffer[cursorRow] = Array(repeating: .blank, count: columns)
        default: break
        }
    }

    private func insertLines(count: Int) {
        let limit = min(count, scrollRegionBottom - cursorRow + 1)
        for _ in 0..<limit {
            buffer.insert(Array(repeating: .blank, count: columns), at: cursorRow)
            if scrollRegionBottom + 1 < buffer.count {
                buffer.remove(at: scrollRegionBottom + 1)
            }
        }
    }

    private func deleteLines(count: Int) {
        let limit = min(count, scrollRegionBottom - cursorRow + 1)
        for _ in 0..<limit {
            buffer.remove(at: cursorRow)
            buffer.insert(Array(repeating: .blank, count: columns), at: scrollRegionBottom)
        }
    }

    /// Full terminal reset.
    public func reset() {
        buffer = Array(repeating: Array(repeating: .blank, count: columns), count: rows)
        cursorRow = 0
        cursorCol = 0
        scrollRegionTop = 0
        scrollRegionBottom = rows - 1
        currentAttributes = []
        currentForeground = .default
        currentBackground = .default
        parserState = .ground
    }

    /// Returns the visible terminal content as a plain string.
    public func plainText() -> String {
        buffer.map { row in
            String(row.map { $0.character })
                .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }.joined(separator: "\n")
    }
}
