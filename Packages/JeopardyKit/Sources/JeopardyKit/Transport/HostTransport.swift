//
//  HostTransport.swift
//  JeopardyKit
//
//  The Host's view of "some way to talk to phones" (Bonjour/TCP on a LAN, a
//  WebSocket relay online, an in-memory fake in tests). The game logic never
//  sees sockets: it consumes `events` and calls `send` / `broadcast`.
//  A transport owns framing, `WireEnvelope` encoding (use `WireCodec`) and
//  the protocol-version check; it surfaces only decoded `ClientMessage`s.
//

import Foundation

/// Identifies one connection (not one player): a phone that reconnects gets
/// a new `ClientConnectionID` but reclaims its seat through `join(playerID:)`.
public struct ClientConnectionID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue.uuidString }
}

/// Who keeps a connection alive and notices when it is dead.
public enum KeepaliveOwner: Sendable, Equatable {
    /// The app does it: the Host sends `ServerMessage.ping` and drops a connection that has been
    /// silent too long, a phone answers with `pong` and drops a Host that has gone quiet. Right for
    /// a transport that has no liveness check of its own (the LAN WebSocket).
    case application
    /// The transport does it (WebSocket-level pings, or a relay that auto-answers "ping" with "pong"
    /// without waking the server, e.g. a Durable Object's `setWebSocketAutoResponse`). The app sends
    /// no ping frames and applies no silence timeout, so no billable frames are spent on keepalive.
    /// The transport MUST then report a dead link itself (`clientDisconnected` / `disconnected`).
    case transport
}

public enum HostTransportEvent: Sendable, Equatable {
    case clientConnected(ClientConnectionID)
    case clientDisconnected(ClientConnectionID)
    case received(ClientConnectionID, ClientMessage)
    /// A frame arrived that could not be decoded or used an unsupported
    /// protocol version. The transport has already dropped it.
    case malformedFrame(ClientConnectionID, reason: String)
}

@MainActor
public protocol HostTransport: AnyObject {
    /// One stream for the transport's lifetime. Iterate it from a single task.
    var events: AsyncStream<HostTransportEvent> { get }

    /// Starts accepting connections and advertising `roomCode`.
    func start(roomCode: String) async throws
    func stop()

    /// Best effort: a send to a dead connection is dropped and the transport
    /// reports `clientDisconnected` instead of throwing.
    func send(_ message: ServerMessage, to connection: ClientConnectionID) async
    func broadcast(_ message: ServerMessage) async
    func disconnect(_ connection: ClientConnectionID)

    /// Defaults to `.application`. See `KeepaliveOwner`.
    var keepaliveOwner: KeepaliveOwner { get }
}

extension HostTransport {
    public var keepaliveOwner: KeepaliveOwner { .application }
}
