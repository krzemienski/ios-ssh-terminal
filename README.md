# iOS SSH Terminal

A VT100 terminal emulator and SSH connection manager for iOS, built from the lessons of 669 tool calls across multiple Claude Code sessions.

## Quick Start

```swift
// Add to Package.swift dependencies:
.package(url: "https://github.com/krzemienski/ios-ssh-terminal", from: "0.1.0")
```

## Architecture

Two core layers:

1. **SSHConnection** — Manages the TCP->SSH handshake->Auth->Channel pipeline with iOS-native NWConnection. Includes keepalive heartbeat to prevent iOS from killing background sockets.

2. **TerminalEmulator** — Full VT100/ANSI escape sequence parser with a character grid. Handles cursor positioning, color sequences (16, 256, and 24-bit), scroll regions, and a configurable scrollback buffer.

## Usage

```swift
let terminal = TerminalEmulator(columns: 80, rows: 24)
terminal.process(Data(sshOutput))
let text = terminal.plainText()

let connection = SSHConnection(config: config) { state in
    print("State: \(state)")
}
try await connection.connect()
```

## Key Lessons from Post 33

- iOS aggressively kills idle TCP connections — keepalive packets every 15 seconds are mandatory
- The VT100 standard is a 1978 protocol with 45 years of organic growth — no parser handles 100% of sequences
- Simulator networking ≠ device networking for SSH connections

## Files

| File | Description |
|------|-------------|
| `SSHConnection.swift` | Connection lifecycle, authentication, keepalive |
| `TerminalEmulator.swift` | VT100 parser, character grid, color/attribute handling |

Part of the [Agentic Development](https://github.com/krzemienski/agentic-development-guide) blog series — Post 33.
