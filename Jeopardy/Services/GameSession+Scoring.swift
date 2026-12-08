//
//  GameSession+Scoring.swift
//  Jeopardy
//
//  The rules that move points and decide who picks next, so the Host doesn't
//  have to do the arithmetic by hand during play:
//
//   - Wrong / Next        takes the clue's effective value off the player on the floor.
//   - Reveal Answer       gives that value to the player on the floor (buzzer clue) or settles
//                         every phone pick (multiple choice).
//   - Board control       goes to whoever answered a buzzer clue correctly, and is who the Host
//                         pre-selects for the next Daily Double.
//   - Daily Double        the Host assigns the answering player and their wager together; the
//                         wager replaces the board value in all of the above.
//
//  "Effective value" is `dailyDoubleWager ?? clue.points`.
//
//  Undo (Nielsen #3): the Host's manual +/- buttons stay for overrides, and the automatic
//  changes are kept in two small ledgers for the current showing of the clue, so they can be
//  taken back exactly: Hide Answer reverses a reveal's awards and the board-control change;
//  Unlock Player and Reset Buzzers refund wrong-answer penalties; re-assigning a Daily Double
//  refunds its penalty. Leaving the clue clears the ledgers (scores stay).
//
//  Final Jeopardy is never auto-scored here: it has its own wager and Correct / Incorrect
//  buttons (`resolveFinalJeopardy`).
//

import Foundation
import JeopardyKit

extension GameSession {

    // MARK: - Values

    /// The largest value on the board: the Daily Double ceiling for a player who is behind.
    var highestBoardValue: Int {
        categories.flatMap(\.clues).map(\.points).max() ?? 0
    }

    /// What a Daily Double wager may be for this player: $5 up to the larger of their
    /// score and the highest board value.
    func dailyDoubleWagerRange(for playerID: UUID) -> ClosedRange<Int>? {
        guard let player = player(playerID) else { return nil }
        let upper = max(player.score, highestBoardValue, 0)
        return min(5, upper)...upper
    }

    /// What this clue is worth right now.
    var effectiveClueValue: Int {
        dailyDoubleWager ?? activeClue?.points ?? 0
    }

    // MARK: - Daily Double

    /// The Host picks who answers the Daily Double on screen and how much they wager. For a
    /// buzzer clue that player gets the floor at once (no race) and everyone else stays
    /// closed out; a multiple-choice Daily Double accepts a pick only from them.
    /// - Returns: false if there is no unrevealed Daily Double, the player is unknown, or the
    ///   wager is outside `dailyDoubleWagerRange`.
    @discardableResult
    func assignDailyDouble(playerID: UUID, wager: Int) -> Bool {
        guard let clue = activeClue, clue.isDailyDouble, !clue.isFinalJeopardy, !isAnswerRevealed,
              let range = dailyDoubleWagerRange(for: playerID), range.contains(wager) else { return false }
        clearDailyDouble()
        dailyDoublePlayerID = playerID
        dailyDoubleWager = wager
        buzzersOpen = false
        buzzQueue.removeAll()
        if interactionMode(for: clue) == .buzzer {
            buzzedPlayerID = playerID
            pendingBroadcasts.append(.buzzLocked(clueID: clue.id, playerID: playerID))
        }
        return true
    }

    /// Takes the assignment back (also called before re-assigning). Refunds any penalty it caused.
    func clearDailyDouble() {
        refundAllPenalties()
        if buzzedPlayerID != nil, buzzedPlayerID == dailyDoublePlayerID { buzzedPlayerID = nil }
        lockedOutPlayerIDs.removeAll()
        dailyDoublePlayerID = nil
        dailyDoubleWager = nil
    }

    // MARK: - Board control

    /// The Host's override: the automatic choice (last correct buzzer answer) can be wrong.
    func setBoardController(_ id: UUID?) {
        guard id == nil || player(id!) != nil else { return }
        boardControllerPlayerID = id
        persist()
    }

    // MARK: - Wrong answers

    /// Takes the effective value off `id` and remembers it, so it can be refunded.
    func penalizeWrong(_ id: UUID) {
        let value = effectiveClueValue
        guard value > 0, player(id) != nil else { return }
        mutatePlayer(id) { $0.score -= value }
        wrongPenalties[id, default: 0] += value
    }

    func refundPenalty(for id: UUID) {
        guard let amount = wrongPenalties.removeValue(forKey: id) else { return }
        mutatePlayer(id) { $0.score += amount }
    }

    func refundAllPenalties() {
        for id in Array(wrongPenalties.keys) { refundPenalty(for: id) }
    }

    // MARK: - Reveal

    /// Settles the clue when the answer is revealed. Called once per reveal (a repeat call is a
    /// no-op because the caller checks `isAnswerRevealed`), and reversible by `undoRevealScoring`.
    func applyRevealScoring(for clue: Clue) {
        floorBeforeReveal = (buzzedPlayerID, buzzQueue)
        controllerBeforeReveal = boardControllerPlayerID
        guard !clue.isFinalJeopardy else { return }

        var awards: [UUID: Int] = [:]
        var newController: UUID?
        let isCorrect: (Int) -> Bool = { $0 == clue.correctChoiceIndex }

        if let dd = dailyDoublePlayerID, let wager = dailyDoubleWager {
            // Only the assigned player is scored on a Daily Double, whatever other phones sent.
            if hasChoices(clue) {
                if let pick = submittedChoicesByPlayer[dd] {
                    awards[dd] = isCorrect(pick) ? wager : -wager
                    if isCorrect(pick) { newController = dd }
                }
            } else if buzzedPlayerID == dd {
                awards[dd] = wager
                newController = dd
            }
        } else if hasChoices(clue) {
            for (playerID, pick) in submittedChoicesByPlayer where player(playerID) != nil {
                awards[playerID] = isCorrect(pick) ? clue.points : -clue.points
            }
            // Several players can be right at once, so multiple choice doesn't move board control.
        } else if let floor = buzzedPlayerID, player(floor) != nil {
            awards[floor] = clue.points
            newController = floor
        }
        // Nobody on the floor (nobody buzzed, or the last in line was marked wrong): no points.

        for (playerID, amount) in awards where amount != 0 {
            mutatePlayer(playerID) { $0.score += amount }
        }
        revealAwards = awards
        if let newController { boardControllerPlayerID = newController; persist() }
    }

    /// Hide Answer: takes back what the reveal did and puts the floor back as it was.
    func undoRevealScoring() {
        for (playerID, amount) in revealAwards where amount != 0 {
            mutatePlayer(playerID) { $0.score -= amount }
        }
        revealAwards = [:]
        if let floorBeforeReveal {
            buzzedPlayerID = floorBeforeReveal.floor
            buzzQueue = floorBeforeReveal.queue
        }
        floorBeforeReveal = nil
        if boardControllerPlayerID != controllerBeforeReveal {
            boardControllerPlayerID = controllerBeforeReveal
            persist()
        }
    }
}
