//
//  BoardDTO.swift
//  JeopardyKit
//
//  What a player's device is allowed to know about the board and the clue on
//  screen. These are deliberately separate from the host's SwiftData models:
//  the types here cannot carry an answer, a correct-choice index or a raw
//  media file, so a bug in the host's projection code cannot leak one. The
//  answer only ever travels in `RevealedAnswerDTO`, after the Host reveals.
//

import Foundation

/// One tile on the board. No question or answer text: a phone only needs to
/// know what is left to play.
public struct ClueTileDTO: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var pointValue: Int
    public var isOpened: Bool
    /// Only true once the tile has been opened. The host's board doesn't show
    /// Daily Doubles before they are played, so a phone must not either.
    public var isDailyDouble: Bool

    public init(id: UUID, pointValue: Int, isOpened: Bool, isDailyDouble: Bool) {
        self.id = id
        self.pointValue = pointValue
        self.isOpened = isOpened
        self.isDailyDouble = isDailyDouble
    }
}

public struct CategoryDTO: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var rulesText: String
    /// Ordered as on the Host's board (top to bottom).
    public var clues: [ClueTileDTO]

    public init(id: UUID, title: String, rulesText: String = "", clues: [ClueTileDTO]) {
        self.id = id
        self.title = title
        self.rulesText = rulesText
        self.clues = clues
    }
}

/// Which input a player's device should show for the clue on screen.
public enum ClueInteractionMode: String, Codable, Equatable, Sendable {
    /// Free-response clue: show the buzzer (see `PlayerBuzzerState`).
    case buzzer
    /// The clue has choices: show them as a selection list instead of a buzzer.
    case multipleChoice
    /// Final Jeopardy, step 1: category only, enter a wager.
    case finalJeopardyWager
    /// Final Jeopardy, step 2: the clue is visible, enter an answer
    /// (a choice if `choices` is non-empty, free text otherwise).
    case finalJeopardyAnswer
}

/// The clue currently on the Host's screen, as a player may see it.
///
/// Strictly NO `answer` and NO `correctChoiceIndex`. Media rule: raw video and
/// audio never cross the wire. A phone shows "Watch on Host Screen" for those
/// and may show a compressed still for an image.
public struct CluePromptDTO: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var categoryTitle: String
    public var pointValue: Int
    /// Empty during the Final Jeopardy wager step (category first, clue after).
    public var question: String
    public var interactionMode: ClueInteractionMode
    public var choices: [String]
    /// Option indices crossed out FOR THIS VIEWER (the Host's shared
    /// crossings plus this player's own 50:50). Never another player's.
    public var eliminatedChoiceIndices: [Int]
    public var hasVideo: Bool
    public var hasAudio: Bool
    /// Downscaled JPEG of the clue image, if it has one.
    public var imageThumbnailData: Data?
    /// The clue has an image. `imageThumbnailData` is sent once per clue per connection and left nil
    /// on later snapshots of the same clue, so this says "keep showing the one you have" (true) or
    /// "there is no image" (false). Additive: an older Host omits it (false) and always sends the bytes.
    public var hasImage: Bool
    /// This clue is a Daily Double. A tile only says so once it is opened (after the reveal), which is
    /// too late for the phone: it must know while the clue is live to show who answers. Additive:
    /// an older Host omits it and it reads as false.
    public var isDailyDouble: Bool

    public init(
        id: UUID,
        categoryTitle: String,
        pointValue: Int,
        question: String,
        interactionMode: ClueInteractionMode,
        choices: [String] = [],
        eliminatedChoiceIndices: [Int] = [],
        hasVideo: Bool = false,
        hasAudio: Bool = false,
        imageThumbnailData: Data? = nil,
        isDailyDouble: Bool = false,
        hasImage: Bool? = nil
    ) {
        self.id = id
        self.categoryTitle = categoryTitle
        self.pointValue = pointValue
        self.question = question
        self.interactionMode = interactionMode
        self.choices = choices
        self.eliminatedChoiceIndices = eliminatedChoiceIndices
        self.hasVideo = hasVideo
        self.hasAudio = hasAudio
        self.imageThumbnailData = imageThumbnailData
        self.isDailyDouble = isDailyDouble
        self.hasImage = hasImage ?? (imageThumbnailData != nil)
    }

    private enum CodingKeys: String, CodingKey {
        case id, categoryTitle, pointValue, question, interactionMode, choices, eliminatedChoiceIndices
        case hasVideo, hasAudio, imageThumbnailData, isDailyDouble, hasImage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        categoryTitle = try c.decode(String.self, forKey: .categoryTitle)
        pointValue = try c.decode(Int.self, forKey: .pointValue)
        question = try c.decode(String.self, forKey: .question)
        interactionMode = try c.decode(ClueInteractionMode.self, forKey: .interactionMode)
        choices = try c.decode([String].self, forKey: .choices)
        eliminatedChoiceIndices = try c.decode([Int].self, forKey: .eliminatedChoiceIndices)
        hasVideo = try c.decode(Bool.self, forKey: .hasVideo)
        hasAudio = try c.decode(Bool.self, forKey: .hasAudio)
        imageThumbnailData = try c.decodeIfPresent(Data.self, forKey: .imageThumbnailData)
        isDailyDouble = try c.decodeIfPresent(Bool.self, forKey: .isDailyDouble) ?? false
        hasImage = try c.decodeIfPresent(Bool.self, forKey: .hasImage) ?? (imageThumbnailData != nil)
    }
}

/// Sent only after the Host reveals. This is the one place an answer travels.
public struct RevealedAnswerDTO: Codable, Equatable, Sendable {
    public var clueID: UUID
    public var answer: String
    /// nil for a free-response clue.
    public var correctChoiceIndex: Int?
    /// Everyone's multiple-choice pick, now that it can no longer be copied.
    public var choiceIndexByPlayer: [UUID: Int]

    public init(clueID: UUID, answer: String, correctChoiceIndex: Int? = nil,
                choiceIndexByPlayer: [UUID: Int] = [:]) {
        self.clueID = clueID
        self.answer = answer
        self.correctChoiceIndex = correctChoiceIndex
        self.choiceIndexByPlayer = choiceIndexByPlayer
    }

    private enum CodingKeys: String, CodingKey {
        case clueID, answer, correctChoiceIndex, choiceIndexByPlayer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clueID = try c.decode(UUID.self, forKey: .clueID)
        answer = try c.decode(String.self, forKey: .answer)
        correctChoiceIndex = try c.decodeIfPresent(Int.self, forKey: .correctChoiceIndex)
        choiceIndexByPlayer = try c.decodeUUIDKeyed(Int.self, forKey: .choiceIndexByPlayer)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(clueID, forKey: .clueID)
        try c.encode(answer, forKey: .answer)
        try c.encodeIfPresent(correctChoiceIndex, forKey: .correctChoiceIndex)
        try c.encodeUUIDKeyed(choiceIndexByPlayer, forKey: .choiceIndexByPlayer)
    }
}

// MARK: - UUID-keyed dictionaries as JSON objects

/// Swift encodes a `[UUID: V]` as a flat array of alternating keys and values,
/// which no other client (or a human reading a log) would guess. These helpers
/// write a normal JSON object keyed by the UUID string instead.
extension KeyedEncodingContainer {
    mutating func encodeUUIDKeyed<V: Encodable>(_ dictionary: [UUID: V], forKey key: Key) throws {
        try encode(Dictionary(uniqueKeysWithValues: dictionary.map { ($0.key.uuidString, $0.value) }), forKey: key)
    }
}

extension KeyedDecodingContainer {
    func decodeUUIDKeyed<V: Decodable>(_ type: V.Type, forKey key: Key) throws -> [UUID: V] {
        let raw = try decode([String: V].self, forKey: key)
        var result: [UUID: V] = [:]
        for (string, value) in raw {
            guard let id = UUID(uuidString: string) else {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: self, debugDescription: "\"\(string)\" is not a UUID")
            }
            result[id] = value
        }
        return result
    }
}
