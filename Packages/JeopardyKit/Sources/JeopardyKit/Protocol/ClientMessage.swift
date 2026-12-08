//
//  ClientMessage.swift
//  JeopardyKit
//
//  Player device -> Host. These are INTENTS, not facts: the host validates
//  every one against the live game and answers with state, never with "ok".
//
//  JSON shape: one flat object, `{"type": "<case>", ...fields}`. The `type`
//  string is an explicit discriminator (not Swift's synthesized enum layout),
//  so the format stays stable if a case is reordered or a non-Swift client
//  is ever written.
//

import Foundation

public enum ClientMessage: Codable, Equatable, Sendable {
    /// First message on a connection. Pass `playerID` to reclaim a seat after
    /// a dropped connection; nil to take a new one. `pin` is the Host's room
    /// PIN, required by a PIN-protected room (the LAN transport); omitted on
    /// the wire when nil, so older senders still decode.
    case join(roomCode: String, name: String, playerID: UUID?, pin: String? = nil)
    /// `clueID` guards against a buzz that was in flight when the clue changed.
    case buzz(clueID: UUID)
    case submitChoice(clueID: UUID, choiceIndex: Int)
    case submitWager(amount: Int)
    /// Send `selectedChoiceIndex` for a multiple-choice Final, `textAnswer`
    /// for a free-text one. Two players sending the same text is fine.
    case submitFinalAnswer(selectedChoiceIndex: Int?, textAnswer: String?)
    case useGimmick(GimmickType, clueID: UUID?)
    /// Reply to `ServerMessage.ping`, echoing its nonce.
    case pong(nonce: Int64)

    private enum CodingKeys: String, CodingKey {
        case type
        case roomCode, name, playerID, pin, clueID, choiceIndex, amount
        case selectedChoiceIndex, textAnswer, gimmick, nonce
    }

    private enum Kind: String, Codable {
        case join, buzz, submitChoice, submitWager, submitFinalAnswer, useGimmick, pong
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .type) {
        case .join:
            self = .join(
                roomCode: try c.decode(String.self, forKey: .roomCode),
                name: try c.decode(String.self, forKey: .name),
                playerID: try c.decodeIfPresent(UUID.self, forKey: .playerID),
                pin: try c.decodeIfPresent(String.self, forKey: .pin))
        case .buzz:
            self = .buzz(clueID: try c.decode(UUID.self, forKey: .clueID))
        case .submitChoice:
            self = .submitChoice(
                clueID: try c.decode(UUID.self, forKey: .clueID),
                choiceIndex: try c.decode(Int.self, forKey: .choiceIndex))
        case .submitWager:
            self = .submitWager(amount: try c.decode(Int.self, forKey: .amount))
        case .submitFinalAnswer:
            self = .submitFinalAnswer(
                selectedChoiceIndex: try c.decodeIfPresent(Int.self, forKey: .selectedChoiceIndex),
                textAnswer: try c.decodeIfPresent(String.self, forKey: .textAnswer))
        case .useGimmick:
            self = .useGimmick(
                try c.decode(GimmickType.self, forKey: .gimmick),
                clueID: try c.decodeIfPresent(UUID.self, forKey: .clueID))
        case .pong:
            self = .pong(nonce: try c.decode(Int64.self, forKey: .nonce))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .join(let roomCode, let name, let playerID, let pin):
            try c.encode(Kind.join, forKey: .type)
            try c.encode(roomCode, forKey: .roomCode)
            try c.encode(name, forKey: .name)
            try c.encodeIfPresent(playerID, forKey: .playerID)
            try c.encodeIfPresent(pin, forKey: .pin)
        case .buzz(let clueID):
            try c.encode(Kind.buzz, forKey: .type)
            try c.encode(clueID, forKey: .clueID)
        case .submitChoice(let clueID, let choiceIndex):
            try c.encode(Kind.submitChoice, forKey: .type)
            try c.encode(clueID, forKey: .clueID)
            try c.encode(choiceIndex, forKey: .choiceIndex)
        case .submitWager(let amount):
            try c.encode(Kind.submitWager, forKey: .type)
            try c.encode(amount, forKey: .amount)
        case .submitFinalAnswer(let selectedChoiceIndex, let textAnswer):
            try c.encode(Kind.submitFinalAnswer, forKey: .type)
            try c.encodeIfPresent(selectedChoiceIndex, forKey: .selectedChoiceIndex)
            try c.encodeIfPresent(textAnswer, forKey: .textAnswer)
        case .useGimmick(let gimmick, let clueID):
            try c.encode(Kind.useGimmick, forKey: .type)
            try c.encode(gimmick, forKey: .gimmick)
            try c.encodeIfPresent(clueID, forKey: .clueID)
        case .pong(let nonce):
            try c.encode(Kind.pong, forKey: .type)
            try c.encode(nonce, forKey: .nonce)
        }
    }
}
