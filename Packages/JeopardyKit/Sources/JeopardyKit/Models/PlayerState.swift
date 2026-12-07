//
//  PlayerState.swift
//  JeopardyKit
//
//  One player in the current game. A plain Codable value (not SwiftData) so
//  it can be snapshotted to disk and sent over the wire without a translation
//  layer. Lives in the host's `GameSession.players`.
//
//  Secrecy: `finalWager`, `finalTextAnswer` and `finalSelectedChoiceIndex`
//  are other players' secrets until the Host resolves them. The host strips
//  them from every snapshot it sends to someone else (see
//  `GameSession.makeSnapshot(roomCode:for:)`); this type does not.
//

import Foundation

public enum FinalResult: String, Codable, Sendable {
    case correct, incorrect
}

public struct PlayerState: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var score: Int = 0
    public var isConnected: Bool = true

    // Gimmicks (power-ups), one use each per game
    public var usedPhoneAFriend: Bool = false
    public var usedFiftyFifty: Bool = false

    // Final Jeopardy
    public var finalWager: Int?
    public var finalTextAnswer: String?
    /// Multiple-choice Final Jeopardy pick. Optional, so snapshots written
    /// before this field existed still decode.
    public var finalSelectedChoiceIndex: Int?
    public var finalResult: FinalResult?   // .correct, .incorrect, or nil while unresolved

    public init(id: UUID = UUID(), name: String, score: Int = 0) {
        self.id = id
        self.name = name
        self.score = score
    }

    public func hasUsed(_ gimmick: GimmickType) -> Bool {
        switch gimmick {
        case .phoneAFriend: return usedPhoneAFriend
        case .fiftyFifty: return usedFiftyFifty
        }
    }

    public mutating func setUsed(_ gimmick: GimmickType, _ used: Bool) {
        switch gimmick {
        case .phoneAFriend: usedPhoneAFriend = used
        case .fiftyFifty: usedFiftyFifty = used
        }
    }

    public var hasUsedAnyGimmick: Bool { usedPhoneAFriend || usedFiftyFifty }
}
