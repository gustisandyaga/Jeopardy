//
//  GameSession.swift
//  Jeopardy
//
//  The single source of truth for the game being played right now: which
//  clues are opened, which options are crossed out, who the players are and
//  what they've scored. SwiftData holds the BOARD (categories and clue
//  content); this holds the MATCH. Keeping them apart means a board can be
//  replayed, exported or swapped without touching a game, and the match state
//  is a plain value graph that can be sent over a network later.
//
//  Persistence: every mutating intent schedules a debounced JSON snapshot
//  (SessionSnapshotStore) so a crash or relaunch doesn't lose the game. On
//  launch ContentView restores it only if every clue ID it mentions still
//  exists on the loaded board; replacing the board resets it
//  (`resetForNewBoard`).
//
//  Views never mutate these properties directly — they call the intent
//  methods below, which keep the rules (50:50 once per clue, a Final
//  Jeopardy result applied exactly once, …) in one place.
//

import Foundation
import Observation

@MainActor
@Observable
final class GameSession {

    // MARK: - Board reference (read-only content)

    /// Kept current by `loadContent`. Views render from their own @Query;
    /// these exist so match logic (and a future network layer) can resolve
    /// clues without a ModelContext.
    private(set) var categories: [Category] = []
    private(set) var finalJeopardyClue: Clue?

    // MARK: - Live match state

    var openedClueIDs: Set<UUID> = []
    private(set) var activeClueID: UUID?
    /// The Clue behind `activeClueID`, held so views don't need a lookup.
    private(set) var activeClue: Clue?
    var isAnswerRevealed: Bool = false

    /// Per-clue crossed-out option indices, keyed by `Clue.id`.
    var eliminatedChoicesByClue: [UUID: Set<Int>] = [:]
    var fiftyFiftyUsedClues: Set<UUID> = []

    // MARK: - Players & buzzer

    var players: [PlayerState] = []
    var buzzersOpen: Bool = false
    var buzzedPlayerID: UUID?
    var buzzQueue: [UUID] = []

    // MARK: - Persistence plumbing

    @ObservationIgnored private let snapshotStore: SessionSnapshotStore?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    /// `snapshotStore: nil` means "don't persist" (previews, render harness).
    /// The app passes `SessionSnapshotStore()` explicitly (ContentView).
    init(snapshotStore: SessionSnapshotStore? = nil) {
        self.snapshotStore = snapshotStore
    }

    // MARK: - Content

    /// Refreshes the board references and drops any match state that points at
    /// a clue which no longer exists (deleted clue, replaced board).
    func loadContent(categories: [Category], finalJeopardyClue: Clue?) {
        self.categories = categories
        self.finalJeopardyClue = finalJeopardyClue

        var valid = Set(categories.flatMap { $0.clues.map(\.id) })
        if let finalJeopardyClue { valid.insert(finalJeopardyClue.id) }

        let before = (openedClueIDs.count, eliminatedChoicesByClue.count, fiftyFiftyUsedClues.count)
        openedClueIDs.formIntersection(valid)
        eliminatedChoicesByClue = eliminatedChoicesByClue.filter { valid.contains($0.key) }
        fiftyFiftyUsedClues.formIntersection(valid)
        if let activeClueID, !valid.contains(activeClueID) { closeActiveClue() }

        if before != (openedClueIDs.count, eliminatedChoicesByClue.count, fiftyFiftyUsedClues.count) {
            persist()
        }
    }

    // MARK: - Clue intents

    func selectClue(_ clue: Clue) {
        activeClueID = clue.id
        activeClue = clue
        isAnswerRevealed = false
        buzzersOpen = false
        buzzedPlayerID = nil
        buzzQueue.removeAll()
    }

    /// Leaves the clue screen. Opened state is kept; only "which clue is on
    /// screen" is cleared.
    func closeActiveClue() {
        activeClueID = nil
        activeClue = nil
        isAnswerRevealed = false
        buzzersOpen = false
        buzzedPlayerID = nil
        buzzQueue.removeAll()
    }

    func revealAnswer() {
        guard let activeClueID else { return }
        isAnswerRevealed = true
        openedClueIDs.insert(activeClueID)
        buzzersOpen = false
        persist()
    }

    /// "Hide Answer" — the clue stays opened (it was played).
    func hideAnswer() {
        isAnswerRevealed = false
    }

    func isOpened(_ clueID: UUID) -> Bool { openedClueIDs.contains(clueID) }

    /// True if this clue has anything `reactivateClue` would reset.
    func hasPlayState(for clueID: UUID) -> Bool {
        openedClueIDs.contains(clueID)
            || !(eliminatedChoicesByClue[clueID] ?? []).isEmpty
            || fiftyFiftyUsedClues.contains(clueID)
    }

    /// How many clues `reactivateAll` would change.
    var playedClueCount: Int {
        var ids = openedClueIDs
        ids.formUnion(eliminatedChoicesByClue.filter { !$0.value.isEmpty }.keys)
        ids.formUnion(fiftyFiftyUsedClues)
        return ids.count
    }

    func reactivateClue(_ clueID: UUID) {
        openedClueIDs.remove(clueID)
        eliminatedChoicesByClue[clueID] = nil
        fiftyFiftyUsedClues.remove(clueID)
        if activeClueID == clueID { isAnswerRevealed = false }
        persist()
    }

    /// Resets every clue's playthrough state. Players and scores are untouched.
    func reactivateAll() {
        openedClueIDs.removeAll()
        eliminatedChoicesByClue.removeAll()
        fiftyFiftyUsedClues.removeAll()
        closeActiveClue()
        persist()
    }

    /// Clears crossed-out options and the 50:50 lock for one clue without
    /// marking it unplayed. Used after the Host edits a clue's options, since
    /// editing can shift option indices.
    func clearChoiceState(for clueID: UUID) {
        eliminatedChoicesByClue[clueID] = nil
        fiftyFiftyUsedClues.remove(clueID)
        persist()
    }

    // MARK: - Multiple choice

    func isEliminated(_ index: Int, in clueID: UUID) -> Bool {
        eliminatedChoicesByClue[clueID]?.contains(index) ?? false
    }

    func eliminateChoice(_ index: Int, in clueID: UUID) {
        eliminatedChoicesByClue[clueID, default: []].insert(index)
        persist()
    }

    func restoreChoice(_ index: Int, in clueID: UUID) {
        eliminatedChoicesByClue[clueID]?.remove(index)
        if eliminatedChoicesByClue[clueID]?.isEmpty == true { eliminatedChoicesByClue[clueID] = nil }
        persist()
    }

    /// Tapping a wrong option crosses it out; tapping it again brings it back.
    func toggleChoiceElimination(_ index: Int, in clueID: UUID) {
        if isEliminated(index, in: clueID) {
            restoreChoice(index, in: clueID)
        } else {
            eliminateChoice(index, in: clueID)
        }
    }

    // MARK: - Gimmicks (power-ups)

    /// nil means "available"; otherwise the reason, which also drives the
    /// badge's tooltip so the Host sees *why* an icon is greyed out.
    func unavailableReason(for gimmick: GimmickType, playerID: UUID, clue: Clue?) -> String? {
        guard let player = player(playerID) else { return "Unknown player" }
        guard !player.hasUsed(gimmick) else { return "Already used" }
        switch gimmick {
        case .phoneAFriend:
            return nil
        case .fiftyFifty:
            guard let clue else { return "No active clue" }
            guard clue.isMultipleChoice else { return "This clue isn't multiple choice" }
            guard !openedClueIDs.contains(clue.id) else { return "Answer already revealed" }
            if fiftyFiftyUsedClues.contains(clue.id) { return "Already used by another player on this clue" }
            if remainingWrongIndices(for: clue).isEmpty { return "No options left to eliminate" }
            return nil
        }
    }

    func usePhoneAFriend(playerID: UUID) {
        guard unavailableReason(for: .phoneAFriend, playerID: playerID, clue: nil) == nil else { return }
        mutatePlayer(playerID) { $0.usedPhoneAFriend = true }
    }

    /// Eliminates up to two wrong options, leaving the correct answer and (if
    /// there were 3+ wrong ones) exactly one wrong option. Locks 50:50 for this
    /// clue — it reveals information to everyone, so a second use would leave
    /// only the correct answer.
    @discardableResult
    func useFiftyFifty(playerID: UUID, on clue: Clue) -> Bool {
        guard unavailableReason(for: .fiftyFifty, playerID: playerID, clue: clue) == nil else { return false }
        let toEliminate = remainingWrongIndices(for: clue).shuffled().prefix(2)
        eliminatedChoicesByClue[clue.id, default: []].formUnion(toEliminate)
        fiftyFiftyUsedClues.insert(clue.id)
        mutatePlayer(playerID) { $0.usedFiftyFifty = true }
        return true
    }

    /// Un-marks a gimmick in case the Host tapped it by mistake.
    func markGimmickUnused(_ gimmick: GimmickType, playerID: UUID) {
        mutatePlayer(playerID) { $0.setUsed(gimmick, false) }
    }

    func resetGimmicks(playerID: UUID) {
        mutatePlayer(playerID) {
            $0.usedPhoneAFriend = false
            $0.usedFiftyFifty = false
        }
    }

    private func remainingWrongIndices(for clue: Clue) -> [Int] {
        let eliminated = eliminatedChoicesByClue[clue.id] ?? []
        return clue.choiceOptions.indices.filter { $0 != clue.correctChoiceIndex && !eliminated.contains($0) }
    }

    // MARK: - Players & scores

    func player(_ id: UUID) -> PlayerState? {
        players.first { $0.id == id }
    }

    @discardableResult
    func addPlayer(named name: String = "New Player") -> PlayerState {
        let player = PlayerState(name: name)
        players.append(player)
        persist()
        return player
    }

    func removePlayer(_ id: UUID) {
        players.removeAll { $0.id == id }
        buzzQueue.removeAll { $0 == id }
        if buzzedPlayerID == id { buzzedPlayerID = nil }
        persist()
    }

    func renamePlayer(_ id: UUID, to name: String) {
        mutatePlayer(id) { $0.name = name }
    }

    func adjustScore(playerID: UUID, by amount: Int) {
        mutatePlayer(playerID) { $0.score += amount }
    }

    func setScore(playerID: UUID, to score: Int) {
        mutatePlayer(playerID) { $0.score = score }
    }

    func resetScore(playerID: UUID) {
        setScore(playerID: playerID, to: 0)
    }

    /// New game with the same roster: every score to 0 and every power-up
    /// available again. Wagers are left alone (see `resetWagers`).
    func resetScores() {
        for index in players.indices {
            players[index].score = 0
            players[index].usedPhoneAFriend = false
            players[index].usedFiftyFifty = false
        }
        persist()
    }

    // MARK: - Final Jeopardy

    /// Pass nil to clear a wager.
    func submitFinalWager(playerID: UUID, wager: Int?) {
        mutatePlayer(playerID) { player in
            // A resolved result has already moved the score; changing the
            // wager underneath it would make Undo reverse the wrong amount.
            guard player.finalResult == nil else { return }
            player.finalWager = wager
        }
    }

    /// Applies the player's wager once: add on correct, subtract on incorrect.
    func resolveFinalJeopardy(playerID: UUID, as result: FinalResult) {
        mutatePlayer(playerID) { player in
            guard player.finalResult == nil, let wager = player.finalWager, wager > 0 else { return }
            player.score += result == .correct ? wager : -wager
            player.finalResult = result
        }
    }

    /// Reverses exactly what `resolveFinalJeopardy` applied.
    func undoFinalResult(playerID: UUID) {
        mutatePlayer(playerID) { player in
            guard let result = player.finalResult, let wager = player.finalWager else { return }
            player.score += result == .correct ? -wager : wager
            player.finalResult = nil
        }
    }

    /// Clears every wager and result without changing any score.
    func resetWagers() {
        for index in players.indices {
            players[index].finalWager = nil
            players[index].finalTextAnswer = nil
            players[index].finalResult = nil
        }
        persist()
    }

    // MARK: - Board replaced

    /// Called when the board is cleared, reset or imported. Everything tied to
    /// the old board's clues is cleared. The roster and scores are kept —
    /// that matches how players behaved before (a board swap never touched
    /// them) — and the on-disk snapshot is rewritten without any clue IDs.
    func resetForNewBoard() {
        openedClueIDs.removeAll()
        eliminatedChoicesByClue.removeAll()
        fiftyFiftyUsedClues.removeAll()
        closeActiveClue()
        for index in players.indices {
            players[index].finalWager = nil
            players[index].finalTextAnswer = nil
            players[index].finalResult = nil
        }
        saveNow()
    }

    // MARK: - Snapshot save / restore

    /// Restores the last snapshot if every clue it mentions exists on the
    /// loaded board. A mismatch (different board, wiped store) discards it.
    func restoreSnapshot(validClueIDs: Set<UUID>) {
        guard let store = snapshotStore, let snapshot = store.load() else { return }
        guard snapshot.referencedClueIDs.isSubset(of: validClueIDs) else {
            store.clear()
            return
        }
        openedClueIDs = Set(snapshot.openedClueIDs)
        eliminatedChoicesByClue = snapshot.eliminatedChoicesByClue.reduce(into: [:]) { result, pair in
            if let id = UUID(uuidString: pair.key) { result[id] = Set(pair.value) }
        }
        fiftyFiftyUsedClues = Set(snapshot.fiftyFiftyUsedClues)
        players = snapshot.players
    }

    func makeSnapshot() -> SessionSnapshot {
        SessionSnapshot(
            openedClueIDs: openedClueIDs.sorted { $0.uuidString < $1.uuidString },
            eliminatedChoicesByClue: eliminatedChoicesByClue.reduce(into: [:]) { result, pair in
                result[pair.key.uuidString] = pair.value.sorted()
            },
            fiftyFiftyUsedClues: fiftyFiftyUsedClues.sorted { $0.uuidString < $1.uuidString },
            players: players
        )
    }

    /// Writes immediately (also called when the app leaves the foreground, so
    /// the debounce window can't lose the last change).
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let snapshotStore else { return }
        let snapshot = makeSnapshot()
        if snapshot.isEmpty {
            snapshotStore.clear()
        } else {
            snapshotStore.save(snapshot)
        }
    }

    private func persist() {
        guard snapshotStore != nil else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    private func mutatePlayer(_ id: UUID, _ change: (inout PlayerState) -> Void) {
        guard let index = players.firstIndex(where: { $0.id == id }) else { return }
        change(&players[index])
        persist()
    }
}
