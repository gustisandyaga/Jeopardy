//
//  ClientTransport.swift
//  JeopardyKit
//
//  A player device's view of its connection to the Host. Mirror image of
//  `HostTransport`: the app consumes `events` and calls `send`.
//

import Foundation

public enum ClientTransportEvent: Sendable, Equatable {
    case connected
    /// The link dropped. The app should reconnect and `join` again with its
    /// saved `playerID` to reclaim its seat.
    case disconnected(reason: String?)
    case received(ServerMessage)
}

@MainActor
public protocol ClientTransport: AnyObject {
    /// One stream for the transport's lifetime. Iterate it from a single task.
    var events: AsyncStream<ClientTransportEvent> { get }

    func connect() async throws
    func send(_ message: ClientMessage) async throws
    func disconnect()

    /// Defaults to `.application`: the app answers `ping` with `pong` and gives up on a Host that has
    /// been silent for too long. A transport that returns `.transport` keeps the link alive itself and
    /// must end `events` (or yield `.disconnected`) when the link dies. See `KeepaliveOwner`.
    var keepaliveOwner: KeepaliveOwner { get }
}

extension ClientTransport {
    public var keepaliveOwner: KeepaliveOwner { .application }
}
