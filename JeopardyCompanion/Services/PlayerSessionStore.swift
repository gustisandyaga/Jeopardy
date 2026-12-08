//
//  PlayerSessionStore.swift
//  JeopardyCompanion
//
//  Everything the phone knows about its seat in a game, in one place: the
//  hosts the browser found, the connection's state, the latest `GameSnapshot`
//  and the player's saved identity. Views read it and call its intent methods;
//  they never touch a transport.
//
//  The snapshot is the source of truth. The store never merges deltas and never
//  predicts a result (a buzz is not "won" until the Host's next snapshot says
//  so); the only local guesses are `optimisticChoice` (so a tap feels instant)
//  and the early-tap cooldown (a phone-side rule, see `buzz`).
//
//  Seat reclaim: `playerID` and `playerName` are saved in UserDefaults and sent
//  on every `join`, so a phone that dropped off Wi-Fi (or was relaunched) gets
//  its old seat, score and lifelines back. The PIN is NOT saved: a phone that
//  loses its link reconnects with the PIN it already typed, but a relaunched app
//  asks again.
//
//  No UIKit here on purpose: haptics and the idle timer live in the views, so
//  the integration harness can compile this file on macOS.
//

import Foundation
import Network
import Observation
import JeopardyKit

@MainActor
@Observable
final class PlayerSessionStore {

    // MARK: - Types

    enum ConnectionState: Equatable {
        case idle
        case connecting
        /// Socket is up; waiting for the Host's `welcome`.
        case joining
        case connected
        /// The link dropped after we had a seat; trying again with the saved `playerID`.
        case reconnecting(attempt: Int)
        case failed(String)
    }

    struct JoinFailure: Equatable {
        /// nil for a network failure (no Host answer at all).
        var reason: RejectionReason?
        var message: String

        /// The PIN field is what the person should fix.
        var isPINProblem: Bool { reason == .invalidPIN }
    }

    /// A short, transient message from the Host (e.g. "Wait for the Host to finish reading.").
    struct Notice: Identifiable, Equatable {
        let id = UUID()
        var text: String
    }

    /// Where to connect and how to join. The PIN lives only here, in memory.
    struct Target: Equatable {
        var endpoint: NWEndpoint
        var hostName: String
        var roomCode: String
        var pin: String
        var name: String
    }

    enum BuzzOutcome: Equatable {
        case sent
        /// Pressed while the Host was still reading: nothing is sent.
        case tooEarly
        /// Buzzers just opened but the early-tap penalty hasn't run out.
        case cooldown
        /// Not a moment when a buzz means anything (already buzzed, locked out, not live…).
        case ignored
    }

    /// Only Final Jeopardy has a phone-side wager. The Daily Double wager is set by the Host.
    enum WagerKind: Equatable { case finalJeopardy }

    struct WagerRequest: Equatable {
        var kind: WagerKind
        var range: ClosedRange<Int>
        /// What was already locked in (Final Jeopardy lets you change it until the Host moves on).
        var currentWager: Int?
    }

    typealias TransportFactory = @MainActor (NWEndpoint) -> any ClientTransport

    // MARK: - Tuning

    static let earlyTapCooldown: Duration = .milliseconds(250)
    /// Silence longer than this on a live link means it is dead (the Host pings every 10 s). Only
    /// applies to a transport that leaves keepalive to the app (`ClientTransport.keepaliveOwner`).
    static let defaultSilenceLimit: Duration = .seconds(25)
    /// On returning to the foreground, suspect the link sooner: iOS suspends sockets.
    static let foregroundSilenceLimit: Duration = .seconds(15)
    static let maxReconnectAttempts = 12

    // MARK: - Observable state

    let browser = LocalBonjourHostBrowser()

    private(set) var connectionState: ConnectionState = .idle
    private(set) var snapshot: GameSnapshot?
    /// Set by `gameEnded`; the podium uses it if a snapshot hasn't caught up.
    private(set) var finalPlayers: [PlayerState]?
    private(set) var joinFailure: JoinFailure?
    private(set) var notice: Notice?
    private(set) var isPractice = false
    private(set) var hostName = ""
    private(set) var playerID: UUID?
    var playerName: String {
        didSet { defaults.set(playerName, forKey: Keys.playerName) }
    }
    /// The multiple-choice pick we just sent, shown until the Host's snapshot confirms it.
    private(set) var optimisticChoice: Int?
    /// Offline demo host, while in Practice / Demo Mode.
    private(set) var practice: PracticeHost?

    // MARK: - Plumbing

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeTransport: TransportFactory
    @ObservationIgnored private var target: Target?
    @ObservationIgnored private var transport: (any ClientTransport)?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var lastHeard: ContinuousClock.Instant = .now
    /// Tunable for tests; production keeps the defaults.
    @ObservationIgnored var silenceLimit: Duration = PlayerSessionStore.defaultSilenceLimit
    @ObservationIgnored var watchdogTick: Duration = .seconds(2)
    /// The active clue's thumbnail, kept while the Host omits it from repeat snapshots (see `apply`).
    @ObservationIgnored private var cachedThumbnail: (clueID: UUID, data: Data)?
    @ObservationIgnored private var earlyTapUntil: ContinuousClock.Instant?
    @ObservationIgnored private var pendingBuzzClueID: UUID?
    @ObservationIgnored private var optimisticClueID: UUID?
    /// My score when the current clue first appeared, to show a delta after the reveal.
    @ObservationIgnored private var scoreBaseline: (clueID: UUID, score: Int)?
    @ObservationIgnored private var reconnectAttempt = 0

    private enum Keys {
        static let playerID = "companion.playerID"
        static let playerName = "companion.playerName"
    }

    init(
        defaults: UserDefaults = .standard,
        makeTransport: @escaping TransportFactory = { LocalBonjourClientTransport(endpoint: $0) }
    ) {
        self.defaults = defaults
        self.makeTransport = makeTransport
        self.playerName = defaults.string(forKey: Keys.playerName) ?? ""
        self.playerID = defaults.string(forKey: Keys.playerID).flatMap(UUID.init(uuidString:))
    }

    // MARK: - Derived state (what views read)

    /// In a room (or trying to get back into one): the screen stays on and
    /// the room UI stays up through a reconnect.
    var isInRoom: Bool {
        switch connectionState {
        case .joining, .connected, .reconnecting: return true
        case .idle, .connecting, .failed: return false
        }
    }

    /// Intents are only sent on a live link.
    var isLive: Bool { connectionState == .connected }

    var myID: UUID? { snapshot?.viewerID ?? (isPractice ? nil : playerID) }

    var me: PlayerState? {
        guard let id = myID else { return nil }
        return snapshot?.players.first { $0.id == id }
    }

    var myBuzzerState: PlayerBuzzerState {
        guard let id = myID else { return .disabled }
        return snapshot?.buzzerStateByPlayer[id] ?? .disabled
    }

    /// 1-based; ties share a rank.
    var rank: Int? {
        guard let me, let players = snapshot?.players else { return nil }
        return 1 + players.filter { $0.score > me.score }.count
    }

    var playerCount: Int { snapshot?.players.count ?? 0 }


    /// The active clue is a Daily Double. Read from the clue itself: the board tile is only
    /// marked once it has been played (after the reveal), which is too late.
    var activeClueIsDailyDouble: Bool { snapshot?.activeClue?.isDailyDouble ?? false }

    /// Change in my score since this clue appeared; nil if unknown.
    var scoreDelta: Int? {
        guard let clueID = snapshot?.activeClue?.id, let baseline = scoreBaseline,
              baseline.clueID == clueID, let me else { return nil }
        return me.score - baseline.score
    }

    /// The Host only allows a player's own 50:50 BEFORE they pick (afterwards it would
    /// tell them which of their options is wrong), so this is false once a pick is in.
    var canUseFiftyFifty: Bool {
        guard isLive, let clue = snapshot?.activeClue, snapshot?.phase == .clueActive,
              clue.interactionMode == .multipleChoice, let me else { return false }
        guard snapshot?.mySubmittedChoiceIndex == nil, optimisticChoice == nil else { return false }
        switch dailyDoubleRole {
        case .other, .waitingForHost: return false
        case .none, .you: break
        }
        return !me.usedFiftyFifty && clue.eliminatedChoiceIndices.count < clue.choices.count - 1
    }

    /// How the active Daily Double concerns this phone. The Host picks who answers and the
    /// wager (the phone never wagers); everyone else just needs to know why they are locked out.
    enum DailyDoubleRole: Equatable {
        /// Not a Daily Double, or already revealed.
        case none
        /// A Daily Double is open but the Host hasn't picked a player yet.
        case waitingForHost
        /// This phone's player answers, for this much.
        case you(wager: Int)
        /// Someone else answers.
        case other(name: String, wager: Int)
    }

    var dailyDoubleRole: DailyDoubleRole {
        guard let snapshot, activeClueIsDailyDouble, snapshot.phase == .clueActive,
              snapshot.revealedAnswer == nil else { return .none }
        guard let id = snapshot.dailyDoublePlayerID, let wager = snapshot.dailyDoubleWager else { return .waitingForHost }
        if id == myID { return .you(wager: wager) }
        let name = snapshot.players.first { $0.id == id }?.name ?? "Another player"
        return .other(name: name, wager: wager)
    }

    /// The wager of the Daily Double, once assigned, for the result screen (it is cleared with the clue).
    var dailyDoubleWager: Int? { snapshot?.dailyDoubleWager }

    /// This player picks the next clue.
    var iHaveBoardControl: Bool {
        guard let id = myID else { return false }
        return snapshot?.boardControllerPlayerID == id
    }

    /// Name of whoever picks the next clue, when it isn't me. nil before anyone has control.
    var boardControllerName: String? {
        guard let id = snapshot?.boardControllerPlayerID, id != myID else { return nil }
        return snapshot?.players.first { $0.id == id }?.name
    }

    /// The wager a player can enter right now, if any. Only Final Jeopardy has one on the phone.
    var wagerRequest: WagerRequest? {
        guard let snapshot, let clue = snapshot.activeClue, snapshot.revealedAnswer == nil else { return nil }
        if snapshot.phase == .finalJeopardy, clue.interactionMode == .finalJeopardyWager {
            return WagerRequest(kind: .finalJeopardy, range: 0...max(me?.score ?? 0, 0), currentWager: me?.finalWager)
        }
        return nil
    }

    // MARK: - Browsing

    func startBrowsing() { browser.start() }
    func stopBrowsing() { browser.stop() }

    // MARK: - Joining and leaving

    /// Joins a Host found by the browser. A Host without a room code in its TXT record can't be joined.
    func join(host: DiscoveredHost, name: String, pin: String) {
        guard let roomCode = host.roomCode else {
            joinFailure = JoinFailure(reason: nil, message: "That Mac isn't advertising a room code. Update Jeopardy on the Mac.")
            return
        }
        join(Target(endpoint: host.endpoint, hostName: host.name, roomCode: roomCode, pin: pin, name: name))
    }

    func join(_ target: Target) {
        endSession()
        joinFailure = nil
        let trimmed = target.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if playerName != trimmed { playerName = trimmed }
        var target = target
        target.name = trimmed
        self.target = target
        hostName = target.hostName
        connectionState = .connecting
        beginRun()
    }

    /// Practice / Demo Mode: an offline Host in memory. Nothing is saved and no network is touched.
    func startPractice() {
        endSession()
        joinFailure = nil
        isPractice = true
        let practice = PracticeHost()
        self.practice = practice
        hostName = "Practice"
        target = Target(endpoint: .url(URL(string: "ws://practice.invalid")!), hostName: "Practice",
                        roomCode: PracticeHost.roomCode, pin: "0000",
                        name: playerName.isEmpty ? "Player" : playerName)
        connectionState = .connecting
        beginRun()
    }

    /// The person chose to leave. Keeps the saved seat, so rejoining the same game reclaims it.
    func leave() {
        endSession()
        joinFailure = nil
    }

    /// The scene became active again. iOS may have silently killed the socket
    /// while the app was in the background, so a link that has been quiet for
    /// too long is dropped (and the run loop reconnects) instead of trusted.
    func appBecameActive() {
        // A transport that owns its keepalive checks its own link; quiet app traffic proves nothing there.
        guard connectionState == .connected, !isPractice, transport?.keepaliveOwner != .transport,
              ContinuousClock.now - lastHeard > Self.foregroundSilenceLimit else { return }
        transport?.disconnect()
    }

    private func endSession() {
        generation += 1
        runTask?.cancel(); runTask = nil
        transport?.disconnect(); transport = nil
        connectionState = .idle
        snapshot = nil
        cachedThumbnail = nil
        finalPlayers = nil
        notice = nil
        optimisticChoice = nil
        pendingBuzzClueID = nil
        scoreBaseline = nil
        earlyTapUntil = nil
        reconnectAttempt = 0
        isPractice = false
        practice = nil
        target = nil
        hostName = ""
    }

    // MARK: - The connection loop

    private func beginRun() {
        let mine = generation
        runTask = Task { [weak self] in await self?.run(generation: mine) }
    }

    private enum Outcome {
        /// Rejected before we had a seat; reconnecting won't help.
        case refused(JoinFailure)
        case dropped(String?)
    }

    private func run(generation mine: Int) async {
        var everJoined = false
        while !Task.isCancelled, mine == generation, let target {
            let transport: any ClientTransport = practice ?? makeTransport(target.endpoint)
            self.transport = transport
            lastHeard = .now

            do {
                try await transport.connect()
            } catch {
                guard !Task.isCancelled, mine == generation else { return }
                if await backOff(after: error.localizedDescription, everJoined: everJoined, generation: mine) { continue }
                return
            }
            guard !Task.isCancelled, mine == generation else { transport.disconnect(); return }
            if connectionState != .connected { connectionState = everJoined ? .reconnecting(attempt: reconnectAttempt) : .joining }

            let outcome = await converse(on: transport, target: target, generation: mine, everJoined: &everJoined)
            guard !Task.isCancelled, mine == generation else { return }
            transport.disconnect()

            switch outcome {
            case .refused(let failure):
                joinFailure = failure
                connectionState = .failed(failure.message)
                self.target = nil
                return
            case .dropped(let reason):
                if await backOff(after: reason, everJoined: everJoined, generation: mine) { continue }
                return
            }
        }
    }

    /// Waits before the next attempt. Returns false when the loop should stop (given up or cancelled).
    private func backOff(after reason: String?, everJoined: Bool, generation mine: Int) async -> Bool {
        guard everJoined else {
            // Never got a seat: say why and let the person decide.
            let message = reason ?? "Couldn't reach the Host."
            joinFailure = JoinFailure(reason: nil, message: message)
            connectionState = .failed(message)
            target = nil
            return false
        }
        reconnectAttempt += 1
        guard reconnectAttempt <= Self.maxReconnectAttempts else {
            // Give up: back to the Join screen with the reason shown there. The saved
            // seat is kept, so joining again reclaims it.
            let message = (reason ?? "Lost the connection to the Host.") + " Your seat is saved; join again to get back in."
            joinFailure = JoinFailure(reason: nil, message: message)
            connectionState = .failed(message)
            target = nil
            return false
        }
        connectionState = .reconnecting(attempt: reconnectAttempt)
        let delays: [Double] = [0.3, 1, 2, 3, 5]
        let seconds = delays[min(reconnectAttempt - 1, delays.count - 1)]
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled && mine == generation
    }

    /// Sends `join`, then handles everything the Host says until the link ends.
    private func converse(
        on transport: any ClientTransport, target: Target, generation mine: Int, everJoined: inout Bool
    ) async -> Outcome {
        do {
            try await transport.send(.join(
                roomCode: target.roomCode, name: target.name,
                playerID: isPractice ? nil : playerID, pin: target.pin))
        } catch {
            return .dropped("Couldn't reach the Host.")
        }

        // Only when the app owns keepalive. A transport that pings by itself (a relay's auto-answered
        // "ping") reports a dead link on its own, and Practice has nothing to keep alive.
        let watchdog: Task<Void, Never>? = transport.keepaliveOwner == .application ? Task { [weak self] in
            while !Task.isCancelled {
                guard let tick = self?.watchdogTick else { return }
                try? await Task.sleep(for: tick)
                guard let self, mine == self.generation else { return }
                if ContinuousClock.now - self.lastHeard > self.silenceLimit {
                    transport.disconnect()   // ends `events`; the loop reconnects
                    return
                }
            }
        } : nil
        defer { watchdog?.cancel() }

        var joined = everJoined
        var endReason: String?
        for await event in transport.events {
            guard mine == generation else { return .dropped(nil) }
            lastHeard = .now
            switch event {
            case .connected:
                break
            case .disconnected(let reason):
                endReason = reason
            case .received(let message):
                if let outcome = handle(message, joined: &joined) {
                    everJoined = joined
                    return outcome
                }
                everJoined = joined
            }
        }
        return .dropped(endReason)
    }

    /// - Returns: an outcome if this message ends the conversation.
    private func handle(_ message: ServerMessage, joined: inout Bool) -> Outcome? {
        switch message {
        case .welcome(let id, let first):
            joined = true
            reconnectAttempt = 0
            if !isPractice {
                playerID = id
                defaults.set(id.uuidString, forKey: Keys.playerID)
            }
            connectionState = .connected
            apply(first)
        case .stateSnapshot(let next):
            apply(next)
        case .buzzersOpened, .buzzLocked:
            break   // hints; the snapshot that follows carries the same fact
        case .ping(let nonce):
            Task { try? await transport?.send(.pong(nonce: nonce)) }
        case .gameEnded(let players):
            finalPlayers = players
        case .rejected(let reason, let text):
            if !joined {
                return .refused(JoinFailure(reason: reason, message: text))
            }
            if reason == .notJoined { return .dropped("The Host lost your seat.") }
            optimisticChoice = nil
            pendingBuzzClueID = nil
            post(text)
        }
        return nil
    }

    /// The Host sends a clue's thumbnail once per connection and omits the bytes on later snapshots of
    /// the same clue (`hasImage` stays true). Keep the bytes by clue id so the image (and its zoom)
    /// stays up; a different clue, no clue, or `hasImage == false` drops the cache.
    private func restoringThumbnail(in next: GameSnapshot) -> GameSnapshot {
        guard var clue = next.activeClue else { cachedThumbnail = nil; return next }
        if let data = clue.imageThumbnailData {
            cachedThumbnail = (clue.id, data)
            return next
        }
        guard clue.hasImage, let cached = cachedThumbnail, cached.clueID == clue.id else {
            if cachedThumbnail?.clueID != clue.id || !clue.hasImage { cachedThumbnail = nil }
            return next
        }
        clue.imageThumbnailData = cached.data
        var restored = next
        restored.activeClue = clue
        return restored
    }

    private func apply(_ received: GameSnapshot) {
        let next = restoringThumbnail(in: received)
        snapshot = next
        let me = next.viewerID.flatMap { id in next.players.first { $0.id == id } }

        if let clue = next.activeClue {
            if scoreBaseline?.clueID != clue.id, let me { scoreBaseline = (clue.id, me.score) }
        } else {
            scoreBaseline = nil
        }
        if next.mySubmittedChoiceIndex != nil || next.activeClue?.id != optimisticClueID {
            optimisticChoice = nil
        }
        if pendingBuzzClueID != next.activeClue?.id
            || (next.viewerID.flatMap { next.buzzerStateByPlayer[$0] }) != .open {
            pendingBuzzClueID = nil
        }
    }

    // MARK: - Intents

    /// A buzz tap.
    ///
    /// Early-tap rule (phone-side, not the Host's): pressing while the Host is
    /// still reading sends nothing and blocks buzzing for `earlyTapCooldown`,
    /// so mashing the button during the question can't win the moment buzzers open.
    @discardableResult
    func buzz(now: ContinuousClock.Instant = .now) -> BuzzOutcome {
        guard isLive, let clue = snapshot?.activeClue, snapshot?.phase == .clueActive,
              clue.interactionMode == .buzzer else { return .ignored }
        // A Daily Double belongs to the player the Host picked; nobody races for it.
        switch dailyDoubleRole {
        case .other, .waitingForHost: return .ignored
        case .none, .you: break
        }
        switch myBuzzerState {
        case .disabled:
            earlyTapUntil = now + Self.earlyTapCooldown
            return .tooEarly
        case .open:
            if let until = earlyTapUntil, now < until { return .cooldown }
            guard pendingBuzzClueID != clue.id else { return .ignored }
            pendingBuzzClueID = clue.id
            fire(.buzz(clueID: clue.id))
            return .sent
        case .active, .queued, .lockedOut:
            return .ignored
        }
    }

    /// Picks (or changes the pick for) a multiple-choice option. Allowed until the Host reveals.
    func submitChoice(_ index: Int) {
        guard isLive, let clue = snapshot?.activeClue, snapshot?.phase == .clueActive,
              clue.interactionMode == .multipleChoice,
              clue.choices.indices.contains(index),
              !clue.eliminatedChoiceIndices.contains(index) else { return }
        switch dailyDoubleRole {
        case .other, .waitingForHost: return   // the Host would refuse it too
        case .none, .you: break
        }
        optimisticChoice = index
        optimisticClueID = clue.id
        fire(.submitChoice(clueID: clue.id, choiceIndex: index))
    }

    func useFiftyFifty() {
        guard canUseFiftyFifty, let clue = snapshot?.activeClue else { return }
        fire(.useGimmick(.fiftyFifty, clueID: clue.id))
    }

    /// - Returns: false if the amount is outside the allowed range (nothing is sent).
    @discardableResult
    func submitWager(_ amount: Int) -> Bool {
        guard isLive, let request = wagerRequest, request.range.contains(amount) else { return false }
        fire(.submitWager(amount: amount))
        return true
    }

    func submitFinalAnswer(choiceIndex: Int) {
        guard isLive, let clue = snapshot?.activeClue, snapshot?.phase == .finalJeopardy,
              clue.interactionMode == .finalJeopardyAnswer,
              clue.choices.indices.contains(choiceIndex),
              !clue.eliminatedChoiceIndices.contains(choiceIndex) else { return }
        fire(.submitFinalAnswer(selectedChoiceIndex: choiceIndex, textAnswer: nil))
    }

    /// - Returns: false if the text is empty after trimming (the Host allows up to 500 characters).
    @discardableResult
    func submitFinalAnswer(text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isLive, snapshot?.phase == .finalJeopardy,
              snapshot?.activeClue?.interactionMode == .finalJeopardyAnswer,
              !trimmed.isEmpty else { return false }
        fire(.submitFinalAnswer(selectedChoiceIndex: nil, textAnswer: String(trimmed.prefix(500))))
        return true
    }

    func clearJoinFailure() { joinFailure = nil }

    func dismissNotice() {
        noticeTask?.cancel()
        notice = nil
    }

    // MARK: - Sending and notices

    /// Sends without making the tap wait: the Host answers with a snapshot, not an "ok".
    private func fire(_ message: ClientMessage) {
        guard let transport else { return }
        Task { [weak self] in
            do { try await transport.send(message) }
            catch { self?.post("Couldn't reach the Host. Trying to reconnect…") }
        }
    }

    private func post(_ text: String) {
        let next = Notice(text: text)
        notice = next
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, self?.notice == next else { return }
            self?.notice = nil
        }
    }
}
