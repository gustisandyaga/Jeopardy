//
//  PracticeHost.swift
//  JeopardyCompanion
//
//  Practice / Demo Mode: a pretend Host that lives in memory and speaks the
//  same `ClientTransport` as the real thing, so every screen runs through the
//  exact code path a live game uses (`PlayerSessionStore` -> snapshots ->
//  views). It lets a solo player, or an App Store reviewer with no Mac, see and
//  try every buzzer state, multiple choice with 50:50, the three Daily Double
//  roles, board control, Final Jeopardy, the reveal and the podium.
//
//  It is NOT a game engine. The person picks a `Scenario` from the practice
//  menu (standing in for the Host's actions: "open buzzers", "reveal"…) and the
//  host reacts to the phone's own taps where that is the point of the screen:
//  buzzing in while buzzers are open gives you the floor, a pick is recorded,
//  50:50 crosses out two wrong options, a wager is bounds-checked like the real
//  Host does.
//
//  Daily Double: like the real Host, the pretend Host assigns the player and the
//  wager (`dailyDoublePlayerID` / `dailyDoubleWager` in the snapshot); the phone
//  never wagers. There is a scene for each role: you, someone else, not yet picked.
//

import Foundation
import CoreGraphics
import ImageIO
import Observation
import JeopardyKit

@MainActor
@Observable
final class PracticeHost: ClientTransport {

    static let roomCode = "DEMO"

    // MARK: - Scenarios (the practice menu)

    enum Scenario: String, CaseIterable, Identifiable {
        case board, boardYourTurn
        case buzzerWaiting, buzzerOpen, youreUp, queued, lockedOut
        case multipleChoice, mcReveal
        case dailyDoubleYou, dailyDoubleOther, dailyDoubleWaiting
        case freeReveal
        case finalWager, finalAnswerChoices, finalAnswerText, finalReveal
        case podium

        var id: String { rawValue }

        static var menu: [Scenario] { allCases }

        var title: String {
            switch self {
            case .board: return "Scoreboard"
            case .boardYourTurn: return "Scoreboard: your turn to pick"
            case .buzzerWaiting: return "Buzzer: Host is reading"
            case .buzzerOpen: return "Buzzer: open"
            case .youreUp: return "Buzzer: you're up"
            case .queued: return "Buzzer: #2 in line"
            case .lockedOut: return "Buzzer: locked out"
            case .multipleChoice: return "Multiple choice + 50:50"
            case .mcReveal: return "Reveal: multiple choice"
            case .dailyDoubleYou: return "Daily Double: you answer"
            case .dailyDoubleOther: return "Daily Double: someone else"
            case .dailyDoubleWaiting: return "Daily Double: Host choosing"
            case .freeReveal: return "Reveal: free response"
            case .finalWager: return "Final Jeopardy: wager"
            case .finalAnswerChoices: return "Final Jeopardy: pick an answer"
            case .finalAnswerText: return "Final Jeopardy: type an answer"
            case .finalReveal: return "Final Jeopardy: result"
            case .podium: return "Game over: podium"
            }
        }

        var symbol: String {
            switch self {
            case .board: return "square.grid.3x3.fill"
            case .boardYourTurn: return "star.fill"
            case .buzzerWaiting: return "lock.fill"
            case .buzzerOpen: return "bell.fill"
            case .youreUp: return "mic.fill"
            case .queued: return "clock.fill"
            case .lockedOut: return "xmark.octagon.fill"
            case .multipleChoice, .mcReveal: return "list.bullet.rectangle.fill"
            case .dailyDoubleYou, .dailyDoubleOther, .dailyDoubleWaiting: return "2.circle.fill"
            case .freeReveal: return "checkmark.seal.fill"
            case .finalWager, .finalAnswerChoices, .finalAnswerText, .finalReveal: return "star.circle.fill"
            case .podium: return "trophy.fill"
            }
        }

        /// What the Host would have done just before this, so a reveal shows a score change.
        fileprivate var lead: Scenario? {
            switch self {
            case .mcReveal: return .multipleChoice
            case .freeReveal: return .youreUp
            case .finalReveal: return .finalWager
            default: return nil
            }
        }
    }

    // MARK: - Public state

    let events: AsyncStream<ClientTransportEvent>
    private(set) var scenario: Scenario = .board

    // MARK: - Private state

    @ObservationIgnored private let continuation: AsyncStream<ClientTransportEvent>.Continuation
    @ObservationIgnored private var joined = false
    @ObservationIgnored private var didConnect = false
    @ObservationIgnored private var meName = "You"

    // What the phone has done in the current scenario.
    @ObservationIgnored private var pick: Int?
    @ObservationIgnored private var eliminated: Set<Int> = []
    @ObservationIgnored private var usedFiftyFifty = false
    @ObservationIgnored private var finalWager: Int?
    @ObservationIgnored private var finalChoice: Int?
    @ObservationIgnored private var finalText: String?
    @ObservationIgnored private var youHaveTheFloor = false

    init() {
        var made: AsyncStream<ClientTransportEvent>.Continuation!
        self.events = AsyncStream { made = $0 }
        self.continuation = made
    }

    // MARK: - ClientTransport

    /// In memory: nothing can go quiet, so the store must not run its silence watchdog on it
    /// (an idle Practice screen used to be dropped after 25 s).
    var keepaliveOwner: KeepaliveOwner { .transport }

    func connect() async throws {
        guard !didConnect else { return }
        didConnect = true
        continuation.yield(.connected)
    }

    func disconnect() {
        continuation.finish()
    }

    func send(_ message: ClientMessage) async throws {
        switch message {
        case .join(_, let name, _, _):
            joined = true
            meName = name.isEmpty ? "You" : name
            continuation.yield(.received(.welcome(playerID: Fixture.meID, snapshot: makeSnapshot())))
        case .pong:
            break
        case .buzz(let clueID):
            guard clueID == Fixture.freeClue.id else { return }
            if scenario == .buzzerOpen {
                youHaveTheFloor = true
                continuation.yield(.received(.buzzLocked(clueID: clueID, playerID: Fixture.meID)))
                emit()
            } else {
                reject(.buzzersClosed, "Wait for the Host to finish reading.")
            }
        case .submitChoice(let clueID, let index):
            guard clueID == Fixture.choiceClue.id, scenario == .multipleChoice else { return }
            guard Fixture.choiceClue.choices.indices.contains(index), !eliminated.contains(index) else {
                reject(.invalidChoice, "That option isn't available."); return
            }
            pick = index
            emit()
        case .useGimmick(let gimmick, _):
            switch gimmick {
            case .fiftyFifty:
                // Same rule as the real Host: not once you've picked, and once per game.
                guard scenario == .multipleChoice, !usedFiftyFifty, pick == nil else {
                    reject(.gimmickUnavailable, "50:50 isn't available right now."); return
                }
                usedFiftyFifty = true
                eliminated = Set(
                    Fixture.choiceChoices.indices
                        .filter { $0 != Fixture.choiceCorrect }
                        .shuffled().prefix(2))
                emit()
            case .phoneAFriend:
                reject(.gimmickUnavailable, "Phone-a-Friend is arranged with the Host.")
            }
        case .submitWager(let amount):
            submitWager(amount)
        case .submitFinalAnswer(let index, let text):
            guard scenario == .finalAnswerChoices || scenario == .finalAnswerText else {
                reject(.wrongPhase, "Final Jeopardy answers aren't open."); return
            }
            if scenario == .finalAnswerChoices {
                guard let index, Fixture.finalChoices.indices.contains(index) else {
                    reject(.invalidChoice, "Pick one of the available options."); return
                }
                finalChoice = index
            } else {
                let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { reject(.invalidAnswer, "Enter an answer."); return }
                finalText = trimmed
            }
            emit()
        }
    }

    // MARK: - The "Host" acting

    /// Moves the pretend game to `next`, sending the snapshots the real Host would.
    func apply(_ next: Scenario) {
        pick = nil; eliminated = []; usedFiftyFifty = false
        finalWager = nil; finalChoice = nil; finalText = nil
        youHaveTheFloor = false

        // A reveal is preceded by the clue being open, so the phone can show what changed.
        if let lead = next.lead {
            scenario = lead
            if lead == .multipleChoice { pick = Fixture.choiceCorrect }
            if lead == .finalWager { finalWager = Fixture.finalWagerDemo }
            emit()
        }
        scenario = next
        if next == .youreUp || next == .dailyDoubleYou { youHaveTheFloor = true }
        if next == .mcReveal { pick = Fixture.choiceCorrect }
        if next == .finalReveal { finalWager = Fixture.finalWagerDemo }
        emit()
        if next == .podium {
            continuation.yield(.received(.gameEnded(finalPlayers: makePlayers())))
        }
    }

    private func submitWager(_ amount: Int) {
        switch scenario {
        case .finalWager:
            guard (0...max(Fixture.meScore, 0)).contains(amount) else {
                reject(.invalidWager, "A wager must be between 0 and your score."); return
            }
            finalWager = amount
            emit()
        default:
            reject(.wrongPhase, "Wagers aren't open.")
        }
    }

    // MARK: - Output

    private func emit() {
        guard joined else { return }
        continuation.yield(.received(.stateSnapshot(makeSnapshot())))
    }

    private func reject(_ reason: RejectionReason, _ text: String) {
        continuation.yield(.received(.rejected(reason: reason, message: text)))
    }

    // MARK: - Snapshot

    private func makePlayers() -> [PlayerState] {
        var me = PlayerState(id: Fixture.meID, name: meName, score: Fixture.meScore)
        me.usedFiftyFifty = usedFiftyFifty
        var ava = PlayerState(id: Fixture.avaID, name: "Ava", score: 1200)
        let ben = PlayerState(id: Fixture.benID, name: "Ben", score: 600)
        let cleo = PlayerState(id: Fixture.cleoID, name: "Cleo", score: 200)
        ava.usedPhoneAFriend = true

        switch scenario {
        case .mcReveal:
            me.score += (pick ?? Fixture.choiceCorrect) == Fixture.choiceCorrect ? 400 : -400
        case .freeReveal:
            me.score += 600
        case .finalWager, .finalAnswerChoices, .finalAnswerText:
            me.finalWager = finalWager
            me.finalSelectedChoiceIndex = finalChoice
            me.finalTextAnswer = finalText
        case .finalReveal:
            me.finalWager = finalWager
            me.finalResult = .correct
            me.score += finalWager ?? 0
            ava.finalWager = 400; ava.finalResult = .incorrect; ava.score -= 400
        case .podium:
            me.score += 500
        default:
            break
        }
        return [ava, me, ben, cleo]
    }

    private func makeSnapshot() -> GameSnapshot {
        let players = makePlayers()
        var buzzer: [UUID: PlayerBuzzerState] = Dictionary(uniqueKeysWithValues: players.map { ($0.id, .disabled) })
        var lockedIn: Set<UUID> = []
        var clue: CluePromptDTO?
        var revealed: RevealedAnswerDTO?
        var phase: GamePhase = .clueActive
        var ddPlayer: UUID?

        switch scenario {
        case .board, .boardYourTurn:
            phase = .board
        case .buzzerWaiting:
            clue = Fixture.freeClue
        case .buzzerOpen:
            clue = Fixture.freeClue
            buzzer[Fixture.meID] = youHaveTheFloor ? .active : .open
        case .youreUp:
            clue = Fixture.freeClue
            buzzer[Fixture.meID] = .active
        case .queued:
            clue = Fixture.freeClue
            buzzer[Fixture.avaID] = .active
            buzzer[Fixture.benID] = .queued(position: 1)
            buzzer[Fixture.meID] = .queued(position: 2)
        case .lockedOut:
            clue = Fixture.freeClue
            buzzer[Fixture.meID] = .lockedOut
        case .multipleChoice, .mcReveal:
            var prompt = Fixture.choiceClue
            prompt.eliminatedChoiceIndices = eliminated.sorted()
            clue = prompt
            lockedIn = [Fixture.avaID]
            if pick != nil { lockedIn.insert(Fixture.meID) }
            if scenario == .mcReveal {
                phase = .answerRevealed
                revealed = RevealedAnswerDTO(
                    clueID: prompt.id, answer: Fixture.choiceChoices[Fixture.choiceCorrect],
                    correctChoiceIndex: Fixture.choiceCorrect,
                    choiceIndexByPlayer: [Fixture.meID: pick ?? Fixture.choiceCorrect,
                                          Fixture.avaID: Fixture.choiceCorrect, Fixture.benID: 0])
            }
        case .dailyDoubleYou:
            clue = Fixture.dailyDoubleClue
            buzzer[Fixture.meID] = .active
            ddPlayer = Fixture.meID
        case .dailyDoubleOther:
            clue = Fixture.dailyDoubleClue
            buzzer[Fixture.avaID] = .active
            ddPlayer = Fixture.avaID
        case .dailyDoubleWaiting:
            clue = Fixture.dailyDoubleClue
        case .freeReveal:
            phase = .answerRevealed
            clue = Fixture.freeClue
            revealed = RevealedAnswerDTO(clueID: Fixture.freeClue.id, answer: "Ada Lovelace")
        case .finalWager:
            phase = .finalJeopardy
            clue = Fixture.finalWagerPrompt
            lockedIn = [Fixture.avaID, Fixture.benID]
            if finalWager != nil { lockedIn.insert(Fixture.meID) }
        case .finalAnswerChoices:
            phase = .finalJeopardy
            clue = Fixture.finalAnswerPrompt(withChoices: true)
            lockedIn = [Fixture.avaID]
            if finalChoice != nil { lockedIn.insert(Fixture.meID) }
        case .finalAnswerText:
            phase = .finalJeopardy
            clue = Fixture.finalAnswerPrompt(withChoices: false)
            lockedIn = [Fixture.avaID]
            if finalText != nil { lockedIn.insert(Fixture.meID) }
        case .finalReveal:
            phase = .finalJeopardy
            clue = Fixture.finalAnswerPrompt(withChoices: false)
            revealed = RevealedAnswerDTO(clueID: Fixture.finalID, answer: "Budapest")
        case .podium:
            phase = .finished
        }

        // Daily Double stays flagged on the tile once opened, like the real Host.
        let activeID = clue?.id
        let categories = Fixture.categories.map { category -> CategoryDTO in
            var copy = category
            copy.clues = category.clues.map { tile in
                var t = tile
                if t.id == activeID { t.isOpened = true; t.isDailyDouble = (t.id == Fixture.dailyDoubleClue.id) }
                return t
            }
            return copy
        }

        return GameSnapshot(
            roomCode: Self.roomCode, phase: phase, viewerID: Fixture.meID,
            categories: categories, activeClue: clue, revealedAnswer: revealed,
            players: players, buzzerStateByPlayer: buzzer, lockedInPlayerIDs: lockedIn,
            mySubmittedChoiceIndex: scenario == .multipleChoice || scenario == .mcReveal ? pick : nil,
            boardControllerPlayerID: scenario == .boardYourTurn ? Fixture.meID : (scenario == .board ? Fixture.avaID : nil),
            dailyDoublePlayerID: ddPlayer,
            dailyDoubleWager: ddPlayer == nil ? nil : Fixture.dailyDoubleWagerDemo)
    }
}

// MARK: - Sample content

private enum Fixture {
    static let meID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!
    static let avaID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A2")!
    static let benID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A3")!
    static let cleoID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A4")!
    static let meScore = 800

    static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }

    static let finalID = id(900)
    static let finalWagerDemo = 500
    static let dailyDoubleWagerDemo = 500

    static let choiceChoices = ["Oxygen", "Carbon dioxide", "Nitrogen", "Helium"]
    static let choiceCorrect = 1
    static let finalChoices = ["Vienna", "Budapest", "Belgrade", "Bratislava"]

    static var categories: [CategoryDTO] {
        [
            CategoryDTO(id: id(1), title: "Science", clues: [
                ClueTileDTO(id: id(11), pointValue: 200, isOpened: true, isDailyDouble: false),
                ClueTileDTO(id: choiceClue.id, pointValue: 400, isOpened: false, isDailyDouble: false),
                ClueTileDTO(id: id(13), pointValue: 600, isOpened: false, isDailyDouble: false),
            ]),
            CategoryDTO(id: id(2), title: "History", clues: [
                ClueTileDTO(id: id(21), pointValue: 200, isOpened: true, isDailyDouble: false),
                ClueTileDTO(id: dailyDoubleClue.id, pointValue: 400, isOpened: false, isDailyDouble: false),
                ClueTileDTO(id: id(23), pointValue: 600, isOpened: false, isDailyDouble: false),
            ]),
            CategoryDTO(id: id(3), title: "Computing", clues: [
                ClueTileDTO(id: id(31), pointValue: 200, isOpened: true, isDailyDouble: false),
                ClueTileDTO(id: id(32), pointValue: 400, isOpened: true, isDailyDouble: false),
                ClueTileDTO(id: freeClue.id, pointValue: 600, isOpened: false, isDailyDouble: false),
            ]),
        ]
    }


    static let freeClue = CluePromptDTO(
        id: id(33), categoryTitle: "Computing", pointValue: 600,
        question: "In 1843 this mathematician published what is often called the first computer program, for Babbage's Analytical Engine.",
        interactionMode: .buzzer, imageThumbnailData: sampleThumbnail())

    static let choiceClue = CluePromptDTO(
        id: id(12), categoryTitle: "Science", pointValue: 400,
        question: "Plants take in this gas from the air to make sugar during photosynthesis.",
        interactionMode: .multipleChoice, choices: choiceChoices, hasAudio: true)

    static let dailyDoubleClue = CluePromptDTO(
        id: id(22), categoryTitle: "History", pointValue: 400,
        question: "In July 1969 this Apollo mission put the first humans on the Moon.",
        interactionMode: .buzzer, hasVideo: true, isDailyDouble: true)

    static let finalWagerPrompt = CluePromptDTO(
        id: finalID, categoryTitle: "World Capitals", pointValue: 0, question: "",
        interactionMode: .finalJeopardyWager)

    static func finalAnswerPrompt(withChoices: Bool) -> CluePromptDTO {
        CluePromptDTO(
            id: finalID, categoryTitle: "World Capitals", pointValue: 0,
            question: "This city on the Danube was formed in 1873 by merging Buda, Óbuda and Pest.",
            interactionMode: .finalJeopardyAnswer, choices: withChoices ? finalChoices : [])
    }

    /// A small gradient JPEG, so the clue-image preview has something to show.
    static func sampleThumbnail() -> Data? {
        let width = 320, height = 180
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [CGColor(red: 0.07, green: 0.24, blue: 0.41, alpha: 1),
                         CGColor(red: 0.91, green: 0.73, blue: 0.14, alpha: 1)] as CFArray,
                locations: [0, 1]) else { return nil }
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
