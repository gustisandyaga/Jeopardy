//
//  PlayerState.swift
//  Jeopardy
//
//  One player in the current game. A plain Codable value (not SwiftData) so it
//  can be snapshotted to disk now and sent over Bonjour / a WebSocket relay
//  later without a translation layer. Lives in `GameSession.players`.
//

import Foundation

enum FinalResult: String, Codable {
    case correct, incorrect
}

struct PlayerState: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var score: Int = 0
    var isConnected: Bool = true

    // Gimmicks (power-ups), one use each per game
    var usedPhoneAFriend: Bool = false
    var usedFiftyFifty: Bool = false

    // Final Jeopardy
    var finalWager: Int?
    var finalTextAnswer: String?
    var finalResult: FinalResult?   // .correct, .incorrect, or nil while unresolved

    init(id: UUID = UUID(), name: String, score: Int = 0) {
        self.id = id
        self.name = name
        self.score = score
    }

    func hasUsed(_ gimmick: GimmickType) -> Bool {
        switch gimmick {
        case .phoneAFriend: return usedPhoneAFriend
        case .fiftyFifty: return usedFiftyFifty
        }
    }

    mutating func setUsed(_ gimmick: GimmickType, _ used: Bool) {
        switch gimmick {
        case .phoneAFriend: usedPhoneAFriend = used
        case .fiftyFifty: usedFiftyFifty = used
        }
    }

    var hasUsedAnyGimmick: Bool { usedPhoneAFriend || usedFiftyFifty }
}
