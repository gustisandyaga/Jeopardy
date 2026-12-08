//
//  LocalBonjourHostTransport.swift
//  Jeopardy
//
//  The Host's LAN transport: a TCP listener that speaks WebSocket (so every
//  message arrives as one framed unit, with no hand-written length prefix) and
//  advertises itself over Bonjour as `_jeopardy-host._tcp`. It owns sockets,
//  framing and `WireEnvelope` encoding (via JeopardyKit's `WireCodec`) and
//  surfaces only decoded `ClientMessage`s as `HostTransportEvent`s. It knows
//  nothing about players, PINs or the game: that is MultiplayerHostCoordinator.
//
//  Lifecycle: one instance is one hosting run. `stop()` cancels the listener
//  and every connection and finishes `events`, so the consuming task ends;
//  to host again, make a new instance.
//
//  Threading: Network.framework callbacks are delivered on the main queue, so
//  every handler runs on the main actor and no state needs a lock. Traffic is
//  a handful of small JSON frames per second; the main queue is not a
//  bottleneck.
//
//  Privacy: the TXT record is readable by anyone on the LAN. It carries the
//  room code and protocol version only, never the PIN.
//

import Foundation
import Network
import JeopardyKit

@MainActor
final class LocalBonjourHostTransport: HostTransport {

    static let serviceType = "_jeopardy-host._tcp"
    /// Phones only ever send small intents; anything bigger is abuse.
    static let maximumInboundFrameBytes = 64 * 1024
    static let maximumConnections = 32

    enum StartError: LocalizedError {
        case alreadyUsed
        case timedOut
        case listenerFailed(String)

        var errorDescription: String? {
            switch self {
            case .alreadyUsed: return "This transport was already started. Create a new one."
            case .timedOut: return "The listener didn't become ready. Check that Local Network access is allowed for Jeopardy in System Settings ▸ Privacy & Security."
            case .listenerFailed(let reason): return reason
            }
        }
    }

    // MARK: - Public surface

    let events: AsyncStream<HostTransportEvent>
    /// The port actually bound (useful when `requestedPort` is nil/0). Set once ready.
    private(set) var port: UInt16?
    /// Called if the listener dies AFTER a successful start (interface gone, etc.).
    var onListenerFailed: (@MainActor (String) -> Void)?

    // MARK: - State

    private let continuation: AsyncStream<HostTransportEvent>.Continuation
    private let requestedPort: UInt16?
    private let advertisesBonjour: Bool
    private var listener: NWListener?
    private var connections: [ClientConnectionID: NWConnection] = [:]
    private var didStart = false
    private var isStopped = false

    /// - Parameters:
    ///   - port: a fixed port, or nil to let the system pick (Bonjour tells phones where it is).
    ///   - advertisesBonjour: false in tests, which connect to the port directly.
    init(port: UInt16? = nil, advertisesBonjour: Bool = true) {
        var made: AsyncStream<HostTransportEvent>.Continuation!
        self.events = AsyncStream { made = $0 }
        self.continuation = made
        self.requestedPort = port
        self.advertisesBonjour = advertisesBonjour
    }

    // MARK: - HostTransport

    func start(roomCode: String) async throws {
        guard !didStart, !isStopped else { throw StartError.alreadyUsed }
        didStart = true

        let webSocket = NWProtocolWebSocket.Options()
        webSocket.autoReplyPing = true
        webSocket.maximumMessageSize = Self.maximumInboundFrameBytes
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)

        let nwPort = requestedPort.flatMap { NWEndpoint.Port(rawValue: $0) } ?? .any
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters, on: nwPort)
        } catch {
            throw StartError.listenerFailed(error.localizedDescription)
        }
        if advertisesBonjour {
            listener.service = NWListener.Service(
                type: Self.serviceType,
                txtRecord: NWTXTRecord([
                    "roomCode": roomCode,
                    "protocolVersion": String(WireProtocol.currentVersion),
                ]))
        }
        self.listener = listener

        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }

        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            var pending: CheckedContinuation<Void, Error>? = ready
            func resolve(_ result: Result<Void, Error>) {
                guard let waiting = pending else { return }
                pending = nil
                waiting.resume(with: result)
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready:
                        self?.port = listener.port?.rawValue
                        resolve(.success(()))
                    case .failed(let error):
                        if pending != nil {
                            resolve(.failure(StartError.listenerFailed(error.localizedDescription)))
                        } else {
                            self?.onListenerFailed?(error.localizedDescription)
                        }
                    default:
                        break
                    }
                }
            }
            listener.start(queue: .main)
            // `.waiting` (e.g. Local Network denied) never becomes `.ready`.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                resolve(.failure(StartError.timedOut))
            }
        }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        for connection in connections.values {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
        connections.removeAll()
        port = nil
        continuation.finish()
    }

    func send(_ message: ServerMessage, to connection: ClientConnectionID) async {
        transmit(message, to: connection)
    }

    func broadcast(_ message: ServerMessage) async {
        for id in connections.keys { transmit(message, to: id) }
    }

    func disconnect(_ connection: ClientConnectionID) {
        drop(connection, notify: true)
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        guard !isStopped, connections.count < Self.maximumConnections else {
            connection.cancel()
            return
        }
        let id = ClientConnectionID()
        connections[id] = connection

        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready:
                    self?.continuation.yield(.clientConnected(id))
                    self?.receiveNext(on: id)
                case .failed, .cancelled:
                    self?.drop(id, notify: true)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func receiveNext(on id: ClientConnectionID) {
        guard let connection = connections[id] else { return }
        connection.receiveMessage { [weak self] data, context, _, error in
            MainActor.assumeIsolated {
                guard let self, self.connections[id] != nil else { return }
                if error != nil {
                    self.drop(id, notify: true)
                    return
                }
                let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                    as? NWProtocolWebSocket.Metadata
                if metadata?.opcode == .close {
                    self.drop(id, notify: true)
                    return
                }
                if let data, !data.isEmpty, metadata?.opcode != .ping, metadata?.opcode != .pong {
                    self.handleFrame(data, from: id)
                }
                self.receiveNext(on: id)
            }
        }
    }

    private func handleFrame(_ data: Data, from id: ClientConnectionID) {
        do {
            let envelope = try WireCodec.decode(ClientMessage.self, from: data)
            continuation.yield(.received(id, envelope.payload))
        } catch WireCodecError.unsupportedVersion(let version) {
            continuation.yield(.malformedFrame(id, reason: "Unsupported protocol version \(version)"))
            transmit(.rejected(reason: .unsupportedProtocolVersion,
                               message: "This Host speaks protocol version \(WireProtocol.currentVersion). Update the app."),
                     to: id)
        } catch {
            continuation.yield(.malformedFrame(id, reason: "Undecodable frame (\(data.count) bytes)"))
        }
    }

    private func transmit(_ message: ServerMessage, to id: ClientConnectionID) {
        guard let connection = connections[id], let data = try? WireCodec.encode(message) else { return }
        let context = NWConnection.ContentContext(
            identifier: "jeopardy.text",
            metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        connection.send(content: data, contentContext: context, isComplete: true,
                        completion: .contentProcessed { [weak self] error in
            guard error != nil else { return }
            MainActor.assumeIsolated { self?.drop(id, notify: true) }
        })
    }

    /// The single exit for a connection: removes it, cancels it, and reports
    /// `clientDisconnected` exactly once however the end came about.
    private func drop(_ id: ClientConnectionID, notify: Bool) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        connection.stateUpdateHandler = nil
        connection.cancel()
        if notify, !isStopped { continuation.yield(.clientDisconnected(id)) }
    }
}
