//
//  LocalBonjourClientTransport.swift
//  JeopardyCompanion
//
//  The phone's LAN link to the Host: one TCP connection speaking WebSocket,
//  the mirror image of `LocalBonjourHostTransport` (same framing: one JSON
//  `WireEnvelope` per text frame, encoded and decoded by JeopardyKit's
//  `WireCodec`). It knows nothing about players, PINs or game rules; that is
//  `PlayerSessionStore`.
//
//  The endpoint is either a Bonjour service found by `LocalBonjourHostBrowser`
//  or, in tests, a `ws://127.0.0.1:port` URL.
//
//  Lifecycle: one instance is one connection. After a drop it yields
//  `.disconnected` and finishes `events`; reconnecting means a new instance
//  (the store does this and re-joins with its saved `playerID`).
//
//  Latency: TCP_NODELAY is on, so a buzz is not held back by Nagle's
//  algorithm. Callbacks are delivered on the main queue, so every handler
//  runs on the main actor and nothing needs a lock.
//

import Foundation
import Network
import JeopardyKit

@MainActor
final class LocalBonjourClientTransport: ClientTransport {

    /// Snapshots carry a small JPEG at most; anything bigger is not from our Host.
    static let maximumInboundFrameBytes = 4 * 1024 * 1024
    static let connectTimeout: Duration = .seconds(8)

    enum ConnectError: LocalizedError {
        case alreadyUsed
        case timedOut
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .alreadyUsed: return "This connection was already used."
            case .timedOut: return "The Host didn't answer. Check that you're on the same Wi-Fi and that Local Network access is allowed for this app in Settings."
            case .failed(let reason): return reason
            }
        }
    }

    enum SendError: LocalizedError {
        case notConnected
        var errorDescription: String? { "Not connected to the Host." }
    }

    // MARK: - Public surface

    let events: AsyncStream<ClientTransportEvent>

    // MARK: - State

    private let continuation: AsyncStream<ClientTransportEvent>.Continuation
    private let endpoint: NWEndpoint
    private var connection: NWConnection?
    private var didStart = false
    private var isOpen = false
    private var isFinished = false
    private var lastWaitingReason: String?

    init(endpoint: NWEndpoint) {
        var made: AsyncStream<ClientTransportEvent>.Continuation!
        self.events = AsyncStream { made = $0 }
        self.continuation = made
        self.endpoint = endpoint
    }

    /// Tests connect straight to a port; no Bonjour involved.
    convenience init(localhostPort port: UInt16) {
        self.init(endpoint: .url(URL(string: "ws://127.0.0.1:\(port)")!))
    }

    // MARK: - ClientTransport

    /// Resolves once the WebSocket handshake finished (`.connected` is also
    /// yielded), or throws. The caller then sends `join`.
    func connect() async throws {
        guard !didStart, !isFinished else { throw ConnectError.alreadyUsed }
        didStart = true

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        let parameters = NWParameters(tls: nil, tcp: tcp)
        let webSocket = NWProtocolWebSocket.Options()
        webSocket.autoReplyPing = true
        webSocket.maximumMessageSize = Self.maximumInboundFrameBytes
        parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)

        let connection = NWConnection(to: endpoint, using: parameters)
        self.connection = connection

        do {
            try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
                let gate = ConnectGate(ready)
                connection.stateUpdateHandler = { [weak self] state in
                    MainActor.assumeIsolated {
                        switch state {
                        case .ready:
                            if gate.isPending {
                                self?.isOpen = true
                                gate.resolve(.success(()))
                            }
                        case .waiting(let error):
                            // Network.framework retries a waiting connection forever and
                            // may recover (e.g. Wi-Fi just reassociating), so wait out the
                            // timeout, then report this reason instead of a bare "timed out".
                            // A common cause is Local Network access being off.
                            self?.lastWaitingReason = Self.describe(error)
                        case .failed(let error):
                            if gate.isPending {
                                gate.resolve(.failure(ConnectError.failed(Self.describe(error))))
                            } else {
                                self?.finish(reason: Self.describe(error))
                            }
                        case .cancelled:
                            if gate.isPending { gate.resolve(.failure(ConnectError.failed("Cancelled."))) }
                            else { self?.finish(reason: nil) }
                        default:
                            break
                        }
                    }
                }
                connection.start(queue: .main)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: Self.connectTimeout)
                    gate.resolve(.failure(self?.lastWaitingReason.map { ConnectError.failed($0) } ?? ConnectError.timedOut))
                }
            }
        } catch {
            teardown()
            throw error
        }

        // From here on a failure is a drop, reported through `events`.
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed(let error): self?.finish(reason: Self.describe(error))
                case .cancelled: self?.finish(reason: nil)
                default: break
                }
            }
        }
        continuation.yield(.connected)
        receiveNext()
    }

    func send(_ message: ClientMessage) async throws {
        guard isOpen, let connection, let data = try? WireCodec.encode(message) else {
            throw SendError.notConnected
        }
        let context = NWConnection.ContentContext(
            identifier: "jeopardy.text",
            metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: data, contentContext: context, isComplete: true,
                            completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    /// The app's own choice to leave: no `.disconnected` event, the stream just ends.
    func disconnect() {
        teardown()
    }

    // MARK: - Receiving

    private func receiveNext() {
        guard let connection, isOpen else { return }
        connection.receiveMessage { [weak self] data, context, _, error in
            MainActor.assumeIsolated {
                guard let self, self.isOpen else { return }
                if let error {
                    self.finish(reason: Self.describe(error))
                    return
                }
                let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                    as? NWProtocolWebSocket.Metadata
                if metadata?.opcode == .close {
                    self.finish(reason: "The Host closed the connection.")
                    return
                }
                if let data, !data.isEmpty, metadata?.opcode != .ping, metadata?.opcode != .pong {
                    if !self.handleFrame(data) { return }
                }
                self.receiveNext()
            }
        }
    }

    /// - Returns: false if the link was ended because the Host speaks a newer protocol.
    private func handleFrame(_ data: Data) -> Bool {
        do {
            let envelope = try WireCodec.decode(ServerMessage.self, from: data)
            continuation.yield(.received(envelope.payload))
        } catch WireCodecError.unsupportedVersion {
            finish(reason: "This Host needs a newer version of the app.")
            return false
        } catch {
            // A message type this build doesn't know. The next snapshot is the
            // source of truth, so skipping one frame is safe.
        }
        return true
    }

    // MARK: - Ending

    /// The single exit for an unwanted end: tells the store once, then ends the stream.
    private func finish(reason: String?) {
        guard !isFinished else { return }
        if isOpen { continuation.yield(.disconnected(reason: reason)) }
        teardown()
    }

    private func teardown() {
        isOpen = false
        isFinished = true
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        continuation.finish()
    }

    private static func describe(_ error: NWError) -> String {
        switch error {
        case .dns(let code) where code == -65570:   // kDNSServiceErr_PolicyDenied
            return "Local Network access is off. Turn it on for this app in Settings ▸ Privacy & Security ▸ Local Network."
        case .posix(let code) where code == .ECONNREFUSED:
            return "The Host refused the connection. Is hosting switched on?"
        case .posix(let code) where code == .ENETDOWN || code == .ENETUNREACH || code == .EHOSTUNREACH:
            return "The Host can't be reached. Check that you're on the same Wi-Fi."
        default:
            return error.localizedDescription
        }
    }
}

/// Resumes the connect continuation exactly once, whichever of "ready",
/// "failed" or "timed out" happens first.
@MainActor
private final class ConnectGate {
    private var pending: CheckedContinuation<Void, Error>?
    init(_ continuation: CheckedContinuation<Void, Error>) { pending = continuation }
    var isPending: Bool { pending != nil }
    func resolve(_ result: Result<Void, Error>) {
        guard let waiting = pending else { return }
        pending = nil
        waiting.resume(with: result)
    }
}
