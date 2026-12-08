//
//  GameSnapshot.swift
//  JeopardyKit
//
//  The whole game as ONE player should see it. The host builds a separate
//  snapshot per recipient, because some of it is secret: another player's
//  50:50 eliminations, their multiple-choice pick, their Final Jeopardy wager
//  and answer. Clients render from the latest snapshot; they never merge
//  deltas, so a reconnecting phone just takes the next one.
//

import Foundation

public enum GamePhase: String, Codable, Equatable, Sendable {
    /// No board loaded yet.
    case lobby
    /// Board visible, no clue open.
    case board
    /// A clue is open and its answer is hidden.
    case clueActive
    /// The Host revealed a regular clue's answer.
    case answerRevealed
    /// The Final Jeopardy clue is open (wager, answer and reveal steps; see
    /// `CluePromptDTO.interactionMode`).
    case finalJeopardy
    case finished
}

/// One player's buzzer, as five explicit states so a phone never has to infer
/// one from a combination of flags.
public enum PlayerBuzzerState: Codable, Equatable, Sendable {
    /// The Host is still reading (or the clue isn't a buzzer clue).
    case disabled
    /// Ready: buzzing now joins the line.
    case open
    /// You buzzed first and have the floor.
    case active
    /// Someone else has the floor and you buzzed after them. `position` is
    /// 1-based: 1 means you are next.
    case queued(position: Int)
    /// You answered wrong (or were disqualified) on this clue.
    case lockedOut

    private enum CodingKeys: String, CodingKey { case state, position }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .state) {
        case "disabled": self = .disabled
        case "open": self = .open
        case "active": self = .active
        case "queued": self = .queued(position: try c.decode(Int.self, forKey: .position))
        case "lockedOut": self = .lockedOut
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .state, in: c, debugDescription: "Unknown buzzer state \"\(other)\"")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .disabled: try c.encode("disabled", forKey: .state)
        case .open: try c.encode("open", forKey: .state)
        case .active: try c.encode("active", forKey: .state)
        case .queued(let position):
            try c.encode("queued", forKey: .state)
            try c.encode(position, forKey: .position)
        case .lockedOut: try c.encode("lockedOut", forKey: .state)
        }
    }
}

public struct GameSnapshot: Codable, Equatable, Sendable {
    public var roomCode: String
    public var phase: GamePhase
    /// The player this snapshot was built for; nil for a host-side or
    /// spectator view.
    public var viewerID: UUID?
    public var categories: [CategoryDTO]
    public var activeClue: CluePromptDTO?
    /// Non-nil only after the Host reveals.
    public var revealedAnswer: RevealedAnswerDTO?
    /// Other players' Final Jeopardy wager and answer are stripped until the
    /// Host resolves that player; the viewer always sees their own.
    public var players: [PlayerState]
    public var buzzerStateByPlayer: [UUID: PlayerBuzzerState]
    /// Players who have submitted a multiple-choice pick or a Final Jeopardy
    /// wager/answer for the current step. Says WHO, never WHAT.
    public var lockedInPlayerIDs: Set<UUID>
    /// The viewer's own multiple-choice pick for the open clue, so a phone
    /// that reconnects still shows what it chose.
    public var mySubmittedChoiceIndex: Int?
    /// Whose turn it is to pick the next clue: whoever most recently answered one
    /// correctly. nil at the start of a game. Public (everyone sees it on the Host's screen).
    public var boardControllerPlayerID: UUID?
    /// Daily Double on screen: the player the Host assigned to answer it, and the wager they
    /// made (both set together by the Host; nil otherwise). The wager is spoken aloud in the
    /// real game, so it is not secret.
    public var dailyDoublePlayerID: UUID?
    public var dailyDoubleWager: Int?

    public init(
        roomCode: String,
        phase: GamePhase,
        viewerID: UUID? = nil,
        categories: [CategoryDTO] = [],
        activeClue: CluePromptDTO? = nil,
        revealedAnswer: RevealedAnswerDTO? = nil,
        players: [PlayerState] = [],
        buzzerStateByPlayer: [UUID: PlayerBuzzerState] = [:],
        lockedInPlayerIDs: Set<UUID> = [],
        mySubmittedChoiceIndex: Int? = nil,
        boardControllerPlayerID: UUID? = nil,
        dailyDoublePlayerID: UUID? = nil,
        dailyDoubleWager: Int? = nil
    ) {
        self.roomCode = roomCode
        self.phase = phase
        self.viewerID = viewerID
        self.categories = categories
        self.activeClue = activeClue
        self.revealedAnswer = revealedAnswer
        self.players = players
        self.buzzerStateByPlayer = buzzerStateByPlayer
        self.lockedInPlayerIDs = lockedInPlayerIDs
        self.mySubmittedChoiceIndex = mySubmittedChoiceIndex
        self.boardControllerPlayerID = boardControllerPlayerID
        self.dailyDoublePlayerID = dailyDoublePlayerID
        self.dailyDoubleWager = dailyDoubleWager
    }

    private enum CodingKeys: String, CodingKey {
        case roomCode, phase, viewerID, categories, activeClue, revealedAnswer, players
        case buzzerStateByPlayer, lockedInPlayerIDs, mySubmittedChoiceIndex
        case boardControllerPlayerID, dailyDoublePlayerID, dailyDoubleWager
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomCode = try c.decode(String.self, forKey: .roomCode)
        phase = try c.decode(GamePhase.self, forKey: .phase)
        viewerID = try c.decodeIfPresent(UUID.self, forKey: .viewerID)
        categories = try c.decode([CategoryDTO].self, forKey: .categories)
        activeClue = try c.decodeIfPresent(CluePromptDTO.self, forKey: .activeClue)
        revealedAnswer = try c.decodeIfPresent(RevealedAnswerDTO.self, forKey: .revealedAnswer)
        players = try c.decode([PlayerState].self, forKey: .players)
        buzzerStateByPlayer = try c.decodeUUIDKeyed(PlayerBuzzerState.self, forKey: .buzzerStateByPlayer)
        lockedInPlayerIDs = Set(try c.decode([UUID].self, forKey: .lockedInPlayerIDs))
        mySubmittedChoiceIndex = try c.decodeIfPresent(Int.self, forKey: .mySubmittedChoiceIndex)
        // Additive (protocol version stays 1): a Host that predates them just omits the keys.
        boardControllerPlayerID = try c.decodeIfPresent(UUID.self, forKey: .boardControllerPlayerID)
        dailyDoublePlayerID = try c.decodeIfPresent(UUID.self, forKey: .dailyDoublePlayerID)
        dailyDoubleWager = try c.decodeIfPresent(Int.self, forKey: .dailyDoubleWager)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(roomCode, forKey: .roomCode)
        try c.encode(phase, forKey: .phase)
        try c.encodeIfPresent(viewerID, forKey: .viewerID)
        try c.encode(categories, forKey: .categories)
        try c.encodeIfPresent(activeClue, forKey: .activeClue)
        try c.encodeIfPresent(revealedAnswer, forKey: .revealedAnswer)
        try c.encode(players, forKey: .players)
        try c.encodeUUIDKeyed(buzzerStateByPlayer, forKey: .buzzerStateByPlayer)
        // Sorted so two identical snapshots produce identical bytes.
        try c.encode(lockedInPlayerIDs.sorted { $0.uuidString < $1.uuidString }, forKey: .lockedInPlayerIDs)
        try c.encodeIfPresent(mySubmittedChoiceIndex, forKey: .mySubmittedChoiceIndex)
        try c.encodeIfPresent(boardControllerPlayerID, forKey: .boardControllerPlayerID)
        try c.encodeIfPresent(dailyDoublePlayerID, forKey: .dailyDoublePlayerID)
        try c.encodeIfPresent(dailyDoubleWager, forKey: .dailyDoubleWager)
    }
}
