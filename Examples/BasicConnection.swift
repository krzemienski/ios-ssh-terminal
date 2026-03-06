/// Example: Establishing an SSH connection and processing terminal output.

import Foundation
import SSHTerminal

// 1. Configure the connection
let config = SSHConfig(
    host: "192.168.1.100",
    port: 22,
    username: "admin",
    authMethod: .password("secret"),
    keepAliveInterval: 15,
    connectionTimeout: 30
)

// 2. Set up the terminal emulator
let terminal = TerminalEmulator(columns: 80, rows: 24, maxScrollback: 10000)

// 3. Create the connection with state monitoring
let connection = SSHConnection(config: config) { state in
    switch state {
    case .connecting:
        print("Connecting to \(config.host)...")
    case .authenticating:
        print("Authenticating as \(config.username)...")
    case .connected:
        print("Connected!")
    case .disconnected:
        print("Disconnected")
    case .failed(let error):
        print("Connection failed: \(error.userMessage)")
    }
}

// 4. Simulate processing incoming data
let sampleOutput = """
\u{1B}[2J\u{1B}[H\u{1B}[32muser@host\u{1B}[0m:\u{1B}[34m~/project\u{1B}[0m$ ls -la
total 42
drwxr-xr-x  8 user user  256 Mar  5 14:32 .
drwxr-xr-x 12 user user  384 Mar  1 09:15 ..
-rw-r--r--  1 user user 1234 Mar  5 14:32 README.md
-rw-r--r--  1 user user 5678 Mar  4 11:20 Package.swift
drwxr-xr-x  4 user user  128 Mar  3 16:45 Sources
"""

terminal.process(Data(sampleOutput.utf8))
print("Terminal content:")
print(terminal.plainText())
print("\nCursor at: row=\(terminal.cursorRow), col=\(terminal.cursorCol)")
print("Scrollback lines: \(terminal.scrollbackBuffer.count)")
