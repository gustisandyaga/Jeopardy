//
//  MultiplayerHostCoordinator.swift
//  Jeopardy
//
//  The glue between a `HostTransport` (sockets) and `GameSession` (rules). It
//  owns the room: code, PIN, which connection is which player, and the loop
//  that keeps every phone's view current.
//
//  What it does for each thing that happens:
//   - a phone connects        -> it is "unseated" until a valid `join`
//   - `join`                  -> room code + PIN checked HERE (the session doesn't
//                                know either), then the session seats the player
//   - any other message       -> `session.handleClientMessage`; the replies go to
//                                the sender only
//   - ANY change to the match -> `broadcastSnapshots()` sends each seated phone its
//                                own scrubbed `GameSnapshot`
//   - a connection drops      -> the player stays seated (score, 50:50, wagers kept)
//                                with `isConnected = false`, so the same phone can
//                                `join` again with its `playerID`
//
//  Rebroadcasting is automatic: `broadcastSnapshots()` builds the snapshots
//  inside `withObservationTracking`, so whatever state a snapshot read is the
//  state that triggers the next broadcast. Host UI actions (select a clue,
//  open buzzers, reveal, adjust a score…) therefore never need to remember to
//  call it, and a change that arrives from a phone is covered the same way.
//  Changes made in one main-actor turn are coalesced into one broadcast, and a
//  snapshot identical to the last one a phone got is not resent.
//
//  Bandwidth: a clue image's thumbnail (~100 KB) is sent to a connection ONCE per clue. Later
//  snapshots of the same clue carry `imageThumbnailData == nil` with `hasImage == true` ("keep what
//  you have"); a new clue, a changed image or a new connection gets the bytes again. The `welcome`
//  already carries the first snapshot, so the broadcast that follows a join skips that connection.
//
//  Keepalive: who pings is the transport's call (`HostTransport.keepaliveOwner`). For `.application`
//  (the LAN transport) the coordinator sends `ping` and drops a silent connection; for `.transport`
//  (a relay that auto-answers a text "ping" without waking the server) it sends nothing and applies no
//  silence timeout, so keepalive costs no billable frames.
//
//  Known limitation (from step 2): a seat is reclaimed by `playerID`, which
//  every player can see in snapshots, so someone who has the PIN could take
//  another player's seat. There is no per-seat token yet.
//

import Foundation
import Observation
import JeopardyKit

@MainActor
@Observable
final class MultiplayerHostCoordinator {

    // MARK: - Observable state (read by the toolbar popover)

    private(set) var isHosting = false
    private(set) var isStarting = false
    /// 4 uppercase letters/digits (no 0/O/1/I: it is read aloud and typed).
    private(set) var roomCode = ""
    /// 4 digits. Required to join. Survives stop/start; `regeneratePIN()` changes it.
    private(set) var roomPIN = ""
    private(set) var listenerError: String?
    /// Which player each seated connection is. A player can briefly have two
    /// (a phone reconnecting before the old socket is noticed dead).
    private(set) var connectionPlayers: [ClientConnectionID: UUID] = [:]

    var connectedPlayerIDs: Set<UUID> { Set(connectionPlayers.values) }
    func isPlayerConnected(_ id: UUID) -> Bool { connectionPlayers.values.contains(id) }

    // MARK: - Tuning

    static let maxFailedPINAttempts = 5
    /// Only used when the transport leaves keepalive to the app (`.application`).
    @ObservationIgnored private let heartbeatInterval: Duration
    @ObservationIgnored private let silenceLimit: Duration

    // MARK: - Plumbing

    @ObservationIgnored private let session: GameSession
    typealias TransportFactory = @MainActor (_ onListenerFailed: @escaping @MainActor (String) -> Void) -> any HostTransport

    /// Gets a callback for "the listener died after starting".
    @ObservationIgnored private let makeTransport: TransportFactory
    @ObservationIgnored private var transport: (any HostTransport)?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?

    /// A connection that has not joined yet, and the ID the session would give it as a new player.
    @ObservationIgnored private var provisionalIDs: [ClientConnectionID: UUID] = [:]
    @ObservationIgnored private var failedPINAttempts: [ClientConnectionID: Int] = [:]
    @ObservationIgnored private var lastSent: [ClientConnectionID: GameSnapshot] = [:]
    /// The thumbnail each connection has already been sent, and for which clue.
    @ObservationIgnored private var sentThumbnail: [ClientConnectionID: (clueID: UUID, data: Data)] = [:]
    @ObservationIgnored private var lastHeard: [ClientConnectionID: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var pingNonce: Int64 = 0
    /// Each broadcast re-subscribes; only the newest subscription may trigger
    /// the next one, or explicit calls would pile up redundant subscribers.
    @ObservationIgnored private var trackingGeneration = 0

    init(
        session: GameSession,
        makeTransport: @escaping TransportFactory = MultiplayerHostCoordinator.lanTransport,
        heartbeatInterval: Duration = .seconds(10),
        silenceLimit: Duration = .seconds(35)
    ) {
        self.session = session
        self.makeTransport = makeTransport
        self.heartbeatInterval = heartbeatInterval
        self.silenceLimit = silenceLimit
    }

    static func lanTransport(onListenerFailed: @escaping @MainActor (String) -> Void) -> any HostTransport {
        let transport = LocalBonjourHostTransport()
        transport.onListenerFailed = onListenerFailed
        return transport
    }

    /// The bound port of the LAN transport (nil otherwise). Tests connect here.
    var listeningPort: UInt16? { (transport as? LocalBonjourHostTransport)?.port }

    // MARK: - Hosting on/off

    func startHosting() async {
        guard !isHosting, !isStarting else { return }
        isStarting = true
        listenerError = nil
        defer { isStarting = false }

        let code = Self.makeRoomCode()
        if roomPIN.isEmpty { roomPIN = Self.makePIN() }
        let transport = makeTransport { [weak self] reason in
            self?.listenerDied(reason)
        }
        do {
            try await transport.start(roomCode: code)
        } catch {
            transport.stop()
            listenerError = error.localizedDescription
            return
        }

        roomCode = code
        self.transport = transport
        // `isConnected` is saved with the roster, so players restored from
        // disk would otherwise look online with nobody connected.
        markEveryoneOffline()
        _ = session.takeBroadcasts()   // hints from before there was a room
        isHosting = true

        eventTask = Task { [weak self] in
            for await event in transport.events { self?.handle(event) }
        }
        // A transport that keeps its own link alive needs no app-level ping (see the file header).
        if transport.keepaliveOwner == .application {
            heartbeatTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let interval = self?.heartbeatInterval else { return }
                    try? await Task.sleep(for: interval)
                    self?.heartbeat()
                }
            }
        }
    }

    func stopHosting() {
        guard transport != nil || isHosting else { return }
        eventTask?.cancel(); eventTask = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        transport?.stop()
        transport = nil
        connectionPlayers.removeAll()
        provisionalIDs.removeAll()
        failedPINAttempts.removeAll()
        lastSent.removeAll()
        sentThumbnail.removeAll()
        lastHeard.removeAll()
        markEveryoneOffline()
        isHosting = false
    }

    /// New joins need the new PIN. Phones already seated stay connected: use
    /// `disconnect(player:)` to remove one.
    func regeneratePIN() {
        var next = Self.makePIN()
        while next == roomPIN { next = Self.makePIN() }
        roomPIN = next
    }

    /// "Kick": closes the player's connection(s). The seat and score stay, so
    /// the player can rejoin, unless the Host has changed the PIN meanwhile.
    func disconnect(player id: UUID) {
        for (connection, player) in connectionPlayers where player == id {
            transport?.disconnect(connection)
        }
    }

    private func listenerDied(_ reason: String) {
        listenerError = reason
        stopHosting()
    }

    private func markEveryoneOffline() {
        for player in session.players where player.isConnected {
            session.setPlayerConnected(player.id, false)
        }
    }

    // MARK: - Events from the transport

    private func handle(_ event: HostTransportEvent) {
        switch event {
        case .clientConnected(let id):
            provisionalIDs[id] = UUID()
            lastHeard[id] = .now
        case .clientDisconnected(let id):
            connectionClosed(id)
        case .received(let id, let message):
            lastHeard[id] = .now
            receive(message, from: id)
        case .malformedFrame:
            break   // the transport already dropped it (and told an old client why)
        }
    }

    private func receive(_ message: ClientMessage, from id: ClientConnectionID) {
        if case .join(let code, let name, let requestedSeat, let pin) = message {
            join(code: code, name: name, requestedSeat: requestedSeat, pin: pin, on: id)
            return
        }
        guard let seat = connectionPlayers[id] else {
            send(.rejected(reason: .notJoined, message: "Join the game first."), to: id)
            return
        }
        let replies = session.handleClientMessage(message, from: seat)
        replies.forEach { send($0, to: id) }
        broadcastSnapshots()
    }

    private func join(code: String, name: String, requestedSeat: UUID?, pin: String?, on id: ClientConnectionID) {
        guard connectionPlayers[id] == nil, let provisional = provisionalIDs[id] else {
            send(.rejected(reason: .wrongPhase, message: "You've already joined."), to: id)
            return
        }
        guard code.uppercased() == roomCode else {
            rejectJoin(.wrongRoom, "That room code isn't this game.", on: id)
            return
        }
        guard let pin, Self.constantTimeEqual(pin, roomPIN) else {
            rejectJoin(.invalidPIN, pin == nil ? "This room needs a PIN." : "Wrong PIN.", on: id)
            return
        }

        if connectionPlayers.isEmpty { _ = session.takeBroadcasts() }   // hints nobody was listening for
        // Normalised: the session echoes this code into the welcome snapshot.
        let normalised = ClientMessage.join(roomCode: roomCode, name: name, playerID: requestedSeat, pin: nil)
        let replies = session.handleClientMessage(normalised, from: provisional)
        guard case .welcome(let seat, _)? = replies.first else {
            replies.forEach { send($0, to: id) }
            return
        }

        // The same seat on an older socket (phone came back before we noticed
        // it was gone): the newest connection wins.
        for (other, player) in connectionPlayers where player == seat && other != id {
            connectionPlayers[other] = nil
            lastSent[other] = nil
            sentThumbnail[other] = nil
            transport?.disconnect(other)
        }
        connectionPlayers[id] = seat
        provisionalIDs[id] = nil
        failedPINAttempts[id] = nil
        session.setPlayerConnected(seat, true)

        // The welcome IS this connection's first snapshot: build it after the seat is marked online
        // (so it shows the player connected), record it as sent, and the broadcast below then only
        // sends to the OTHER phones. A new connection always gets the thumbnail (nothing recorded yet).
        let first = session.makeSnapshot(roomCode: roomCode, for: seat)
        lastSent[id] = first
        sentThumbnail[id] = nil
        send(.welcome(playerID: seat, snapshot: outgoing(first, to: id)), to: id)
        replies.dropFirst().forEach { send($0, to: id) }
        broadcastSnapshots()
    }

    private func rejectJoin(_ reason: RejectionReason, _ text: String, on id: ClientConnectionID) {
        send(.rejected(reason: reason, message: text), to: id)
        let failures = (failedPINAttempts[id] ?? 0) + 1
        failedPINAttempts[id] = failures
        if failures >= Self.maxFailedPINAttempts {
            transport?.disconnect(id)   // a graceful cancel: the rejection above is still delivered
        }
    }

    private func connectionClosed(_ id: ClientConnectionID) {
        provisionalIDs[id] = nil
        failedPINAttempts[id] = nil
        lastSent[id] = nil
        sentThumbnail[id] = nil
        lastHeard[id] = nil
        guard let player = connectionPlayers.removeValue(forKey: id) else { return }
        // Keep the seat. Offline only if no newer connection holds it.
        if !connectionPlayers.values.contains(player) {
            session.setPlayerConnected(player, false)
        }
        broadcastSnapshots()
    }

    private func heartbeat() {
        guard isHosting else { return }
        let now = ContinuousClock.now
        for (connection, heard) in lastHeard where now - heard > silenceLimit {
            transport?.disconnect(connection)
        }
        pingNonce += 1
        for connection in lastHeard.keys { send(.ping(nonce: pingNonce), to: connection) }
    }

    // MARK: - Sending

    private func send(_ message: ServerMessage, to id: ClientConnectionID) {
        guard let transport else { return }
        Task { await transport.send(message, to: id) }
    }

    /// Sends every seated phone its own snapshot (skipping any that is
    /// unchanged), after the quick "hint" messages the session queued.
    /// Call it after anything that might change what a phone sees; it is also
    /// called automatically when the session changes (see the file header).
    func broadcastSnapshots() {
        guard isHosting else { return }

        let hints = session.takeBroadcasts()
        var snapshots: [(ClientConnectionID, UUID, GameSnapshot)] = []
        trackingGeneration += 1
        let generation = trackingGeneration
        // Reading inside the tracking block is what subscribes us to every
        // piece of state these snapshots depend on.
        withObservationTracking {
            snapshots = connectionPlayers.map { connection, player in
                (connection, player, session.makeSnapshot(roomCode: roomCode, for: player))
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.trackingGeneration == generation else { return }
                self.broadcastSnapshots()
            }
        }

        for (connection, _, snapshot) in snapshots {
            for hint in hints { send(hintForRecipient(hint, snapshot: snapshot), to: connection) }
        }
        for (connection, _, snapshot) in snapshots where lastSent[connection] != snapshot {
            lastSent[connection] = snapshot
            send(.stateSnapshot(outgoing(snapshot, to: connection)), to: connection)
        }
    }

    /// The snapshot as it goes on the wire: a thumbnail this connection already has, for the same clue
    /// and the same bytes, is left out (`hasImage` still says it exists). Anything else (a different
    /// clue, a changed image, a new connection) sends the bytes and records them.
    private func outgoing(_ snapshot: GameSnapshot, to id: ClientConnectionID) -> GameSnapshot {
        guard var clue = snapshot.activeClue, let data = clue.imageThumbnailData else {
            sentThumbnail[id] = nil   // no image now: the next one is new again
            return snapshot
        }
        if let sent = sentThumbnail[id], sent.clueID == clue.id, sent.data == data {
            clue.imageThumbnailData = nil
            var trimmed = snapshot
            trimmed.activeClue = clue
            return trimmed
        }
        sentThumbnail[id] = (clue.id, data)
        return snapshot
    }

    /// `gameEnded` carries the roster; the session queues it unscrubbed, so
    /// swap in the recipient's own (already scrubbed) view of the players.
    private func hintForRecipient(_ hint: ServerMessage, snapshot: GameSnapshot) -> ServerMessage {
        if case .gameEnded = hint { return .gameEnded(finalPlayers: snapshot.players) }
        return hint
    }

    // MARK: - Codes

    private static func makeRoomCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<4).map { _ in alphabet.randomElement()! })
    }

    private static func makePIN() -> String {
        String(format: "%04d", Int.random(in: 0...9999))
    }

    /// Doesn't stop at the first differing character. (Over a 4-digit PIN this
    /// is hygiene, not the defence: the attempt limit is.)
    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
