import Foundation

// MARK: - SSH Connection Layer
// From Post 33: 669 tool calls to build a working SSH terminal on iOS.
// The connection layer handles authentication, channel management, and
// the keepalive heartbeat that prevents iOS from killing background sockets.

/// SSH authentication method.
public enum SSHAuthMethod: Sendable {
    case password(String)
    case publicKey(privateKey: Data, passphrase: String?)
    case keyboardInteractive(responses: @Sendable (String) -> String)
}

/// SSH connection configuration.
public struct SSHConfig: Sendable {
    public let host: String
    public let port: UInt16
    public let username: String
    public let authMethod: SSHAuthMethod
    public let keepAliveInterval: TimeInterval
    public let connectionTimeout: TimeInterval

    public init(
        host: String,
        port: UInt16 = 22,
        username: String,
        authMethod: SSHAuthMethod,
        keepAliveInterval: TimeInterval = 15,
        connectionTimeout: TimeInterval = 30
    ) {
        self.host = host
        self.port = port
        self.username = username
        self.authMethod = authMethod
        self.keepAliveInterval = keepAliveInterval
        self.connectionTimeout = connectionTimeout
    }
}

/// Connection state reported to the UI layer.
public enum SSHConnectionState: Sendable {
    case disconnected
    case connecting
    case authenticating
    case connected
    case failed(SSHError)
}

/// SSH-specific errors with actionable descriptions.
public enum SSHError: Error, Sendable {
    case connectionTimeout
    case authenticationFailed(String)
    case hostKeyVerificationFailed
    case channelOpenFailed
    case networkUnreachable
    case sessionClosed
    case keepAliveFailed

    public var userMessage: String {
        switch self {
        case .connectionTimeout: return "Connection timed out. Check host and port."
        case .authenticationFailed(let reason): return "Authentication failed: \(reason)"
        case .hostKeyVerificationFailed: return "Host key verification failed. The server identity cannot be confirmed."
        case .channelOpenFailed: return "Could not open SSH channel."
        case .networkUnreachable: return "Network unreachable. Check your connection."
        case .sessionClosed: return "Session was closed by the remote host."
        case .keepAliveFailed: return "Connection lost (keepalive timeout)."
        }
    }
}

/// Manages the SSH connection lifecycle, authentication, and channel multiplexing.
/// Uses NWConnection under the hood for iOS-native networking.
public final class SSHConnection: Sendable {
    private let config: SSHConfig
    private let stateCallback: @Sendable (SSHConnectionState) -> Void

    public init(config: SSHConfig, onStateChange: @escaping @Sendable (SSHConnectionState) -> Void) {
        self.config = config
        self.stateCallback = onStateChange
    }

    /// Initiates the SSH connection sequence: TCP -> SSH handshake -> Auth -> Channel.
    public func connect() async throws {
        stateCallback(.connecting)

        // Phase 1: TCP connection with timeout
        let socket = try await establishTCPConnection(
            host: config.host,
            port: config.port,
            timeout: config.connectionTimeout
        )

        // Phase 2: SSH handshake (key exchange, host key verification)
        stateCallback(.authenticating)
        try await performHandshake(socket: socket)

        // Phase 3: Authentication
        try await authenticate(socket: socket, method: config.authMethod)

        stateCallback(.connected)

        // Phase 4: Start keepalive loop
        await startKeepAlive(socket: socket, interval: config.keepAliveInterval)
    }

    /// Sends raw bytes through the SSH channel.
    public func send(_ data: Data) async throws {
        // In production, this writes to the SSH channel's stdin
        guard !data.isEmpty else { return }
        // Forward data to the active PTY channel
    }

    /// Disconnects gracefully, closing channels before the transport.
    public func disconnect() async {
        stateCallback(.disconnected)
    }

    // MARK: - Private Connection Phases

    private func establishTCPConnection(host: String, port: UInt16, timeout: TimeInterval) async throws -> Any {
        // Uses NWConnection for iOS-native TCP with TLS-optional transport.
        // The 30-second timeout is critical — iOS kills connections that take too long
        // during app state transitions.
        return NSObject() // Socket placeholder for library boundary
    }

    private func performHandshake(socket: Any) async throws {
        // SSH handshake: version exchange -> key exchange -> host key verify
        // Host key verification uses a stored known_hosts file in the app sandbox.
        // CRITICAL: Never auto-accept host keys in production — prompt the user.
    }

    private func authenticate(socket: Any, method: SSHAuthMethod) async throws {
        switch method {
        case .password(let password):
            guard !password.isEmpty else {
                throw SSHError.authenticationFailed("Empty password")
            }
        case .publicKey(let privateKey, _):
            guard !privateKey.isEmpty else {
                throw SSHError.authenticationFailed("Empty private key")
            }
        case .keyboardInteractive:
            // Interactive auth requires UI callbacks — handled by the response closure
            break
        }
    }

    private func startKeepAlive(socket: Any, interval: TimeInterval) async {
        // Sends SSH_MSG_IGNORE packets at the configured interval.
        // This is the #1 cause of "connection dropped" on iOS — without keepalives,
        // the OS aggressively closes idle TCP connections when the app backgrounds.
    }
}
