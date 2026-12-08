//
//  ServerMessage.swift
//  JeopardyKit
//
//  Host -> player device. Same flat `{"type": ..., fields}` shape as
//  `ClientMessage`.
//
//  `stateSnapshot` is the source of truth. `buzzersOpened` and `buzzLocked`
//  are low-latency hints so a phone can react (haptic, "too slow") before the
//  next snapshot arrives; a client that ignores them still ends up correct.
//

import Foundation

/// Why the host refused an intent. Machine-readable so a phone can word it
/// in its own language and style; `ServerMessage.rejected` also carries text.
public enum RejectionReason: String, Codable, Equatable, Sendable {
    case wrongRoom
    /// The room is PIN-protected and the join had no PIN or the wrong one.
    case invalidPIN
    case notJoined
    case wrongPhase
    case staleClue
    case buzzersClosed
    case alreadyBuzzed
    case lockedOut
    case invalidChoice
    case invalidWager
    case invalidAnswer
    case gimmickUnavailable
    case unsupportedProtocolVersion
}

public enum ServerMessage: Codable, Equatable, Sendable {
    /// Reply to `join`: your seat plus the current state.
    case welcome(playerID: UUID, snapshot: GameSnapshot)
    case rejected(reason: RejectionReason, message: String)
    case stateSnapshot(GameSnapshot)
    case buzzersOpened(clueID: UUID)
    /// Someone won the buzz. Everyone else's snapshot moves to queued/open.
    case buzzLocked(clueID: UUID, playerID: UUID)
    case ping(nonce: Int64)
    case gameEnded(finalPlayers: [PlayerState])

    private enum CodingKeys: String, CodingKey {
        case type
        case playerID, snapshot, reason, message, clueID, nonce, finalPlayers
    }

    private enum Kind: String, Codable {
        case welcome, rejected, stateSnapshot, buzzersOpened, buzzLocked, ping, gameEnded
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .type) {
        case .welcome:
            self = .welcome(
                playerID: try c.decode(UUID.self, forKey: .playerID),
                snapshot: try c.decode(GameSnapshot.self, forKey: .snapshot))
        case .rejected:
            self = .rejected(
                reason: try c.decode(RejectionReason.self, forKey: .reason),
                message: try c.decode(String.self, forKey: .message))
        case .stateSnapshot:
            self = .stateSnapshot(try c.decode(GameSnapshot.self, forKey: .snapshot))
        case .buzzersOpened:
            self = .buzzersOpened(clueID: try c.decode(UUID.self, forKey: .clueID))
        case .buzzLocked:
            self = .buzzLocked(
                clueID: try c.decode(UUID.self, forKey: .clueID),
                playerID: try c.decode(UUID.self, forKey: .playerID))
        case .ping:
            self = .ping(nonce: try c.decode(Int64.self, forKey: .nonce))
        case .gameEnded:
            self = .gameEnded(finalPlayers: try c.decode([PlayerState].self, forKey: .finalPlayers))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .welcome(let playerID, let snapshot):
            try c.encode(Kind.welcome, forKey: .type)
            try c.encode(playerID, forKey: .playerID)
            try c.encode(snapshot, forKey: .snapshot)
        case .rejected(let reason, let message):
            try c.encode(Kind.rejected, forKey: .type)
            try c.encode(reason, forKey: .reason)
            try c.encode(message, forKey: .message)
        case .stateSnapshot(let snapshot):
            try c.encode(Kind.stateSnapshot, forKey: .type)
            try c.encode(snapshot, forKey: .snapshot)
        case .buzzersOpened(let clueID):
            try c.encode(Kind.buzzersOpened, forKey: .type)
            try c.encode(clueID, forKey: .clueID)
        case .buzzLocked(let clueID, let playerID):
            try c.encode(Kind.buzzLocked, forKey: .type)
            try c.encode(clueID, forKey: .clueID)
            try c.encode(playerID, forKey: .playerID)
        case .ping(let nonce):
            try c.encode(Kind.ping, forKey: .type)
            try c.encode(nonce, forKey: .nonce)
        case .gameEnded(let finalPlayers):
            try c.encode(Kind.gameEnded, forKey: .type)
            try c.encode(finalPlayers, forKey: .finalPlayers)
        }
    }
}
