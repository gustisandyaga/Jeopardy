//
//  Clue.swift
//  Jeopardy
//
//  Created by Gusti Sandyaga Putra Wardhana on 30/04/26.
//

import Foundation
import SwiftData

/// Persistent clue CONTENT only. Everything that changes while a game is being
/// played (opened, crossed-out options, 50:50 used, scores) lives in
/// `GameSession`, keyed by `Clue.id` — see Services/GameSession.swift.
@Model
final class Clue {
    /// Stable identity used as the key for live match state (and, later, for
    /// talking about a clue over the network).
    @Attribute(.unique) var id: UUID = UUID()

    /// nil only for the Final Jeopardy clue, which belongs to no column.
    var category: Category?
    var question: String
    var answer: String
    var points: Int

    var isFinalJeopardy: Bool = false

    // Special clue types — surfaced as a full-screen announcement (with audio)
    // before the question/answer is shown. In practice these are mutually
    // exclusive (the editor treats them as a single picker), but they're
    // stored as separate bools so nothing stops a future rule variant from
    // wanting both.
    var isDailyDouble: Bool = false
    var isMultiplePeople: Bool = false

    // MARK: Multiple choice (optional)
    //
    // When enabled, ClueDetailView shows `choiceOptions` as tappable rows
    // instead of (or alongside) the free-text `answer`. Which options have
    // been crossed out, and whether 50:50 was used, is match state: see
    // `GameSession.eliminatedChoicesByClue` / `fiftyFiftyUsedClues`.
    var isMultipleChoice: Bool = false
    var choiceOptions: [String] = []
    var correctChoiceIndex: Int = 0

    // Media (optional, pick at most one — see ClueMediaView for display precedence)
    @Attribute(.externalStorage) var imageData: Data?
    @Attribute(.externalStorage) var audioData: Data?
    // Video files are copied into the app's Application Support folder by
    // MediaStore; this stores only the filename within that folder (not a
    // raw external URL, which wouldn't survive the sandbox between launches).
    var videoFileName: String?

    // Optional image shown alongside (or instead of) the text answer, purely
    // to make the reveal more fun for the Host (memes, photo answers, etc).
    // If this is set, the editor no longer requires answer text.
    @Attribute(.externalStorage) var answerImageData: Data?

    init(id: UUID = UUID(), category: Category?, question: String, answer: String, points: Int,
         imageData: Data? = nil, videoFileName: String? = nil, audioData: Data? = nil,
         answerImageData: Data? = nil,
         isFinalJeopardy: Bool = false,
         isDailyDouble: Bool = false, isMultiplePeople: Bool = false,
         isMultipleChoice: Bool = false, choiceOptions: [String] = [],
         correctChoiceIndex: Int = 0) {
        self.id = id
        self.category = category
        self.question = question
        self.answer = answer
        self.points = points
        self.imageData = imageData
        self.videoFileName = videoFileName
        self.audioData = audioData
        self.answerImageData = answerImageData
        self.isFinalJeopardy = isFinalJeopardy
        self.isDailyDouble = isDailyDouble
        self.isMultiplePeople = isMultiplePeople
        self.isMultipleChoice = isMultipleChoice
        self.choiceOptions = choiceOptions
        self.correctChoiceIndex = correctChoiceIndex
    }

    /// True if this clue needs a full-screen announcement (Daily Double,
    /// Multiple People, or Final Jeopardy) shown before its question/answer.
    var needsAnnouncement: Bool {
        isDailyDouble || isMultiplePeople || isFinalJeopardy
    }
}
