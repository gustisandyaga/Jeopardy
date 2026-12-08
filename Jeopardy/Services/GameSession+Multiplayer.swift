//
//  GameSession+Multiplayer.swift
//  Jeopardy
//
//  The Host's side of the JeopardyKit wire protocol, kept apart from the core
//  match rules in GameSession.swift:
//
//   - Projection:  `makeSnapshot(roomCode:for:)` turns the match into what ONE
//     player may know. The secrets (answers, correct choice, other players'
//     picks, 50:50 eliminations, Final wagers/answers) are stripped HERE, so
//     the DTOs never have to be trusted to behave.
//   - Intents:     `handleClientMessage(_:from:)` validates a phone's request
//     against the live game and either applies it or says why not.
//   - Host buzzer controls: open/close, wrong/correct, lock-out.
//
//  This file does no I/O. A transport coordinator (next step) wires it up:
//
//      let replies = session.handleClientMessage(message, from: playerID)
//      send(replies, to: connection)                // answers to the sender
//      broadcast(session.takeBroadcasts())          // hints for everyone
//      for each player: send(.stateSnapshot(session.makeSnapshot(
//          roomCode: code, for: player.id)))        // fresh per-player state
//
//  Snapshots are per player because they differ per player; they are the
//  source of truth, so a client that drops a broadcast hint still ends up
//  correct.
//

import Foundation
import JeopardyKit

extension GameSession {

    // MARK: - Projection

    var phase: GamePhase {
        if isGameEnded { return .finished }
        if categories.isEmpty && finalJeopardyClue == nil { return .lobby }
        guard let activeClue else { return .board }
        if activeClue.isFinalJeopardy { return .finalJeopardy }
        return isAnswerRevealed ? .answerRevealed : .clueActive
    }

    /// True when the clue has options to pick from (so phones show a list
    /// instead of the buzzer).
    func hasChoices(_ clue: Clue) -> Bool {
        clue.isMultipleChoice && !clue.choiceOptions.isEmpty
    }

    func interactionMode(for clue: Clue) -> ClueInteractionMode {
        if clue.isFinalJeopardy {
            return finalJeopardyStage == .wagering ? .finalJeopardyWager : .finalJeopardyAnswer
        }
        return hasChoices(clue) ? .multipleChoice : .buzzer
    }

    /// The five buzzer states, from this player's point of view.
    func buzzerState(for playerID: UUID) -> PlayerBuzzerState {
        guard let clue = activeClue, phase == .clueActive, interactionMode(for: clue) == .buzzer else {
            return .disabled
        }
        if lockedOutPlayerIDs.contains(playerID) { return .lockedOut }
        if buzzedPlayerID == playerID { return .active }
        if let index = buzzQueue.firstIndex(of: playerID) { return .queued(position: index + 1) }
        return buzzersOpen ? .open : .disabled
    }

    /// Options crossed out for this viewer: the Host's shared crossings plus
    /// the viewer's own 50:50. Never anyone else's.
    func eliminatedIndices(for clue: Clue, viewer: UUID?) -> [Int] {
        var gone = eliminatedChoicesByClue[clue.id] ?? []
        if let viewer { gone.formUnion(personalEliminationsByClue[clue.id]?[viewer] ?? []) }
        return gone.sorted()
    }

    func makeSnapshot(roomCode: String, for playerID: UUID?) -> GameSnapshot {
        let phase = self.phase
        return GameSnapshot(
            roomCode: roomCode,
            phase: phase,
            viewerID: playerID,
            categories: boardDTO(),
            activeClue: activeClue.map { promptDTO(for: $0, viewer: playerID) },
            revealedAnswer: revealedAnswerDTO(),
            players: players.map { scrubbed($0, viewer: playerID) },
            buzzerStateByPlayer: Dictionary(uniqueKeysWithValues: players.map { ($0.id, buzzerState(for: $0.id)) }),
            lockedInPlayerIDs: lockedInPlayerIDs(),
            mySubmittedChoiceIndex: playerID.flatMap(submittedChoiceIndex(of:)),
            boardControllerPlayerID: boardControllerPlayerID,
            dailyDoublePlayerID: dailyDoublePlayerID,
            dailyDoubleWager: dailyDoubleWager)
    }

    private func boardDTO() -> [CategoryDTO] {
        categories.sorted { $0.displayOrder < $1.displayOrder }.map { category in
            CategoryDTO(
                id: category.id,
                title: category.title,
                rulesText: category.rulesText,
                clues: category.clues.sorted { $0.points < $1.points }.map { clue in
                    let opened = openedClueIDs.contains(clue.id)
                    return ClueTileDTO(
                        id: clue.id,
                        pointValue: clue.points,
                        isOpened: opened,
                        // The Host's board doesn't mark Daily Doubles before
                        // they're played; a phone must not either.
                        isDailyDouble: opened && clue.isDailyDouble)
                })
        }
    }

    private func promptDTO(for clue: Clue, viewer: UUID?) -> CluePromptDTO {
        let mode = interactionMode(for: clue)
        // Final Jeopardy shows the category first and the clue only once
        // answering starts, so nothing about the clue leaves before then.
        let isHidden = mode == .finalJeopardyWager
        return CluePromptDTO(
            id: clue.id,
            categoryTitle: clue.category?.title ?? "Final Jeopardy",
            pointValue: clue.isFinalJeopardy ? 0 : clue.points,
            question: isHidden ? "" : clue.question,
            interactionMode: mode,
            choices: isHidden || !hasChoices(clue) ? [] : clue.choiceOptions,
            eliminatedChoiceIndices: isHidden ? [] : eliminatedIndices(for: clue, viewer: viewer),
            // Raw video/audio never cross the wire; phones say "Watch on Host
            // Screen". Only a compressed still of an image goes.
            hasVideo: !isHidden && clue.videoFileName != nil,
            hasAudio: !isHidden && clue.audioData != nil,
            imageThumbnailData: isHidden ? nil : activeClueThumbnail,
            // The live clue is on the Host's screen already, so the phone may know it is a Daily Double
            // (the board tile, by contrast, stays unmarked until it has been played).
            isDailyDouble: clue.isDailyDouble && !clue.isFinalJeopardy,
            // True even when the coordinator later strips the bytes from a repeat snapshot.
            hasImage: !isHidden && activeClueThumbnail != nil)
    }

    private func revealedAnswerDTO() -> RevealedAnswerDTO? {
        guard isAnswerRevealed, let clue = activeClue else { return nil }
        var picks: [UUID: Int]
        if clue.isFinalJeopardy {
            // Final picks become public one player at a time, as the Host resolves them.
            picks = players.reduce(into: [:]) { result, player in
                if player.finalResult != nil, let pick = player.finalSelectedChoiceIndex { result[player.id] = pick }
            }
        } else {
            picks = submittedChoicesByPlayer
        }
        return RevealedAnswerDTO(
            clueID: clue.id,
            answer: clue.answer,
            correctChoiceIndex: hasChoices(clue) ? clue.correctChoiceIndex : nil,
            choiceIndexByPlayer: picks)
    }

    /// Other players' Final wager and answer are secret until the Host
    /// resolves that player. A nil viewer (spectator/host view) sees none.
    private func scrubbed(_ player: PlayerState, viewer: UUID?) -> PlayerState {
        guard player.id != viewer, player.finalResult == nil else { return player }
        var copy = player
        copy.finalWager = nil
        copy.finalTextAnswer = nil
        copy.finalSelectedChoiceIndex = nil
        return copy
    }

    private func lockedInPlayerIDs() -> Set<UUID> {
        guard let clue = activeClue else { return [] }
        switch interactionMode(for: clue) {
        case .buzzer:
            return []
        case .multipleChoice:
            return Set(submittedChoicesByPlayer.keys)
        case .finalJeopardyWager:
            return Set(players.filter { $0.finalWager != nil }.map(\.id))
        case .finalJeopardyAnswer:
            return Set(players.filter { $0.finalTextAnswer != nil || $0.finalSelectedChoiceIndex != nil }.map(\.id))
        }
    }

    private func submittedChoiceIndex(of playerID: UUID) -> Int? {
        guard let clue = activeClue else { return nil }
        return clue.isFinalJeopardy ? player(playerID)?.finalSelectedChoiceIndex : submittedChoicesByPlayer[playerID]
    }

    // MARK: - Host buzzer controls

    /// "Host finished reading": phones go from disabled to open. Only for a
    /// buzzer clue whose answer isn't showing.
    @discardableResult
    func openBuzzers() -> Bool {
        guard let clue = activeClue, phase == .clueActive, interactionMode(for: clue) == .buzzer else { return false }
        // A Daily Double is answered by the one player the Host assigns: no buzzer race.
        guard !clue.isDailyDouble else { return false }
        if !buzzersOpen { pendingBroadcasts.append(.buzzersOpened(clueID: clue.id)) }
        buzzersOpen = true
        return true
    }

    /// Stops new buzzes. Whoever already has the floor or a place in line keeps it.
    func closeBuzzers() {
        buzzersOpen = false
    }

    /// The player on the floor answered wrong: the clue's effective value comes off their score,
    /// they're locked out of this clue, and the next in line (if any) gets the floor. The
    /// Host's manual +/- stay available for overrides.
    func markBuzzedAnswerWrong() {
        guard let wrong = buzzedPlayerID else { return }
        penalizeWrong(wrong)
        lockedOutPlayerIDs.insert(wrong)
        buzzedPlayerID = nil
        promoteNextBuzzer()
    }

    /// The player on the floor answered right: buzzing ends for this clue.
    /// (No Host control calls this: Reveal Answer settles the clue, see GameSession+Scoring.)
    func markBuzzedAnswerCorrect() {
        buzzersOpen = false
        buzzedPlayerID = nil
        buzzQueue.removeAll()
    }

    /// Host "start the buzz over" for the current clue: nobody has the floor,
    /// the line and every lock-out are cleared, and buzzers close until the
    /// Host opens them again. Multiple-choice picks are not touched.
    func resetBuzzers() {
        refundAllPenalties()
        buzzersOpen = false
        buzzedPlayerID = nil
        buzzQueue.removeAll()
        lockedOutPlayerIDs.removeAll()
        // A Daily Double keeps its player on the floor: resetting the buzz doesn't un-assign it.
        if dailyDoublePlayerID != nil, let clue = activeClue, interactionMode(for: clue) == .buzzer {
            buzzedPlayerID = dailyDoublePlayerID
        }
    }

    /// Disqualifies a player from this clue (also the way to undo nothing: see `unlockPlayer`).
    func lockOutPlayer(_ id: UUID) {
        lockedOutPlayerIDs.insert(id)
        buzzQueue.removeAll { $0 == id }
        if buzzedPlayerID == id {
            buzzedPlayerID = nil
            promoteNextBuzzer()
        }
    }

    /// Host undo for a mistaken lock-out.
    func unlockPlayer(_ id: UUID) {
        lockedOutPlayerIDs.remove(id)
        refundPenalty(for: id)
    }

    private func promoteNextBuzzer() {
        guard let clueID = activeClueID, !buzzQueue.isEmpty else { return }
        let next = buzzQueue.removeFirst()
        buzzedPlayerID = next
        pendingBroadcasts.append(.buzzLocked(clueID: clueID, playerID: next))
    }

    // MARK: - Host Final Jeopardy / game controls

    /// Wagers are in: show the clue and take answers.
    func beginFinalJeopardyAnswering() {
        guard activeClue?.isFinalJeopardy == true else { return }
        finalJeopardyStage = .answering
    }

    func endGame() {
        isGameEnded = true
        pendingBroadcasts.append(.gameEnded(finalPlayers: players))
    }

    func setPlayerConnected(_ id: UUID, _ connected: Bool) {
        mutatePlayer(id) { $0.isConnected = connected }
    }

    /// Hints for every connected player, produced by host intents and by
    /// `handleClientMessage`. Returns and clears them.
    func takeBroadcasts() -> [ServerMessage] {
        defer { pendingBroadcasts.removeAll() }
        return pendingBroadcasts
    }

    // MARK: - Per-player 50:50

    /// A phone's own 50:50: crosses out up to two wrong options for THIS
    /// player only, so using it doesn't hand information to anyone else (the
    /// Host-driven `useFiftyFifty` is the shared, on-screen one). Not allowed
    /// after the answer is revealed or once the player has already picked.
    @discardableResult
    func usePersonalFiftyFifty(playerID: UUID, on clue: Clue) -> Bool {
        guard activeClueID == clue.id, !isAnswerRevealed, hasChoices(clue),
              let player = player(playerID), !player.usedFiftyFifty else { return false }
        if clue.isFinalJeopardy {
            guard finalJeopardyStage == .answering, player.finalSelectedChoiceIndex == nil,
                  player.finalResult == nil else { return false }
        } else {
            guard submittedChoicesByPlayer[playerID] == nil else { return false }
        }

        let gone = Set(eliminatedIndices(for: clue, viewer: playerID))
        let candidates = clue.choiceOptions.indices.filter { $0 != clue.correctChoiceIndex && !gone.contains($0) }
        guard !candidates.isEmpty else { return false }

        personalEliminationsByClue[clue.id, default: [:]][playerID, default: []]
            .formUnion(candidates.shuffled().prefix(2))
        mutatePlayer(playerID) { $0.usedFiftyFifty = true }   // also schedules the save
        return true
    }

    // MARK: - Client intents

    /// Validates and applies one message from a player's device.
    ///
    /// - Returns: replies for the SENDER only (`welcome`, `rejected`). Success
    ///   of anything else is silent: the caller sends fresh snapshots and any
    ///   `takeBroadcasts()` afterwards.
    /// - Parameter playerID: the sender's seat. For `.join` it is the ID to
    ///   give a NEW player; a `.join` that reclaims an existing seat returns
    ///   that seat's ID in `.welcome`, and the caller must use it from then on.
    ///   The caller also validates `join.roomCode` before calling (the session
    ///   doesn't know the room code).
    func handleClientMessage(_ message: ClientMessage, from playerID: UUID) -> [ServerMessage] {
        if case .join(let roomCode, let name, let requestedID, _) = message {
            return [join(roomCode: roomCode, name: name, requestedID: requestedID, provisionalID: playerID)]
        }
        guard player(playerID) != nil else {
            return reject(.notJoined, "Join the game first.")
        }

        switch message {
        case .join:
            return []   // handled above
        case .pong:
            return []   // liveness is the transport's business
        case .buzz(let clueID):
            return buzz(clueID: clueID, playerID: playerID)
        case .submitChoice(let clueID, let index):
            return submitChoice(clueID: clueID, index: index, playerID: playerID)
        case .submitWager(let amount):
            return submitWager(amount, playerID: playerID)
        case .submitFinalAnswer(let index, let text):
            return submitFinalAnswer(choiceIndex: index, text: text, playerID: playerID)
        case .useGimmick(let gimmick, let clueID):
            return useGimmick(gimmick, clueID: clueID, playerID: playerID)
        }
    }

    private func reject(_ reason: RejectionReason, _ text: String) -> [ServerMessage] {
        [.rejected(reason: reason, message: text)]
    }

    private func join(roomCode: String, name: String, requestedID: UUID?, provisionalID: UUID) -> ServerMessage {
        let seat: UUID
        if let existing = requestedID.flatMap({ player($0) }) ?? player(provisionalID) {
            seat = existing.id
            setPlayerConnected(seat, true)
        } else {
            let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
            seat = addPlayer(id: provisionalID, named: cleaned.isEmpty ? "Player" : String(cleaned.prefix(24))).id
        }
        return .welcome(playerID: seat, snapshot: makeSnapshot(roomCode: roomCode, for: seat))
    }

    private func buzz(clueID: UUID, playerID: UUID) -> [ServerMessage] {
        guard let clue = activeClue, clue.id == clueID else {
            return reject(.staleClue, "That clue is no longer on screen.")
        }
        guard phase == .clueActive, interactionMode(for: clue) == .buzzer else {
            return reject(.wrongPhase, "This clue doesn't use the buzzer.")
        }
        guard !clue.isDailyDouble else {
            return reject(.wrongPhase, "A Daily Double isn't played with the buzzer.")
        }
        guard !lockedOutPlayerIDs.contains(playerID) else {
            return reject(.lockedOut, "You're locked out of this clue.")
        }
        guard buzzersOpen else {
            return reject(.buzzersClosed, "Wait for the Host to finish reading.")
        }
        guard buzzedPlayerID != playerID, !buzzQueue.contains(playerID) else {
            return reject(.alreadyBuzzed, "You've already buzzed.")
        }
        if buzzedPlayerID == nil {
            buzzedPlayerID = playerID
            pendingBroadcasts.append(.buzzLocked(clueID: clueID, playerID: playerID))
        } else {
            buzzQueue.append(playerID)
        }
        return []
    }

    /// A pick can be changed until the Host reveals (no information is gained
    /// by waiting: nobody else's pick is visible), which forgives a mis-tap.
    private func submitChoice(clueID: UUID, index: Int, playerID: UUID) -> [ServerMessage] {
        guard let clue = activeClue, clue.id == clueID else {
            return reject(.staleClue, "That clue is no longer on screen.")
        }
        guard phase == .clueActive, interactionMode(for: clue) == .multipleChoice else {
            return reject(.wrongPhase, "This clue isn't taking choices right now.")
        }
        if clue.isDailyDouble {
            guard dailyDoublePlayerID != nil else {
                return reject(.wrongPhase, "Wait for the Host to set up the Daily Double.")
            }
            guard dailyDoublePlayerID == playerID else {
                return reject(.wrongPhase, "Only the Daily Double player answers this one.")
            }
        }
        guard clue.choiceOptions.indices.contains(index),
              !eliminatedIndices(for: clue, viewer: playerID).contains(index) else {
            return reject(.invalidChoice, "That option isn't available.")
        }
        submittedChoicesByPlayer[playerID] = index
        return []
    }

    private func submitWager(_ amount: Int, playerID: UUID) -> [ServerMessage] {
        guard let clue = activeClue, clue.isFinalJeopardy,
              finalJeopardyStage == .wagering, !isAnswerRevealed,
              let player = player(playerID), player.finalResult == nil else {
            return reject(.wrongPhase, "Wagers aren't open.")
        }
        guard amount >= 0, amount <= max(player.score, 0) else {
            return reject(.invalidWager, "A wager must be between 0 and your score.")
        }
        submitFinalWager(playerID: playerID, wager: amount)
        return []
    }

    private func submitFinalAnswer(choiceIndex: Int?, text: String?, playerID: UUID) -> [ServerMessage] {
        guard let clue = activeClue, clue.isFinalJeopardy,
              finalJeopardyStage == .answering, !isAnswerRevealed,
              let player = player(playerID), player.finalResult == nil else {
            return reject(.wrongPhase, "Final Jeopardy answers aren't open.")
        }
        if hasChoices(clue) {
            guard let choiceIndex, clue.choiceOptions.indices.contains(choiceIndex),
                  !eliminatedIndices(for: clue, viewer: playerID).contains(choiceIndex) else {
                return reject(.invalidChoice, "Pick one of the available options.")
            }
            mutatePlayer(playerID) {
                $0.finalSelectedChoiceIndex = choiceIndex
                $0.finalTextAnswer = nil
            }
        } else {
            let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 500 else {
                return reject(.invalidAnswer, "Enter an answer (up to 500 characters).")
            }
            // Identical answers from different players are fine: each is stored
            // against its own player, nothing is keyed by the text.
            mutatePlayer(playerID) {
                $0.finalTextAnswer = trimmed
                $0.finalSelectedChoiceIndex = nil
            }
        }
        return []
    }

    private func useGimmick(_ gimmick: GimmickType, clueID: UUID?, playerID: UUID) -> [ServerMessage] {
        switch gimmick {
        case .phoneAFriend:
            guard unavailableReason(for: .phoneAFriend, playerID: playerID, clue: nil) == nil else {
                return reject(.gimmickUnavailable, "You've already used Phone-a-Friend.")
            }
            usePhoneAFriend(playerID: playerID)
            return []
        case .fiftyFifty:
            guard let clue = activeClue, clueID == nil || clueID == clue.id else {
                return reject(.staleClue, "That clue is no longer on screen.")
            }
            guard usePersonalFiftyFifty(playerID: playerID, on: clue) else {
                return reject(.gimmickUnavailable, "50:50 isn't available right now.")
            }
            return []
        }
    }
}
