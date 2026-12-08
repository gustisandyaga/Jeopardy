//
//  main.swift: integration checks for the Host multiplayer stack.
//
//  Real LocalBonjourHostTransport (listening on an ephemeral localhost port, no
//  Bonjour advertising), real MultiplayerHostCoordinator and GameSession, and
//  WebSocket clients built on NWConnection that speak JeopardyKit's wire format.
//  Prints one line per check; exit code 1 if any failed.
//

import Foundation
import Network
import SwiftData
import JeopardyKit

// MARK: - Tiny assertion helper

setvbuf(stdout, nil, _IOLBF, 0)   // keep earlier lines visible if a later check crashes
var failures = 0
var passes = 0
func check(_ condition: Bool, _ label: String) {
    if condition { passes += 1; print("  ok   \(label)") }
    else { failures += 1; print("  FAIL \(label)") }
}
func section(_ title: String) { print("\n\(title)") }

// MARK: - WebSocket test client

final class TestClient {
    private let connection: NWConnection
    private(set) var inbox: [ServerMessage] = []
    private(set) var isClosed = false

    init(port: UInt16) {
        let ws = NWProtocolWebSocket.Options()
        let params = NWParameters.tcp
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        connection = NWConnection(to: .url(URL(string: "ws://127.0.0.1:\(port)")!), using: params)
    }

    /// true once the WebSocket handshake finished; false if it failed or timed out.
    func connect(timeout: Double = 3) async -> Bool {
        var ready = false
        connection.stateUpdateHandler = { [weak self] state in
            if ProcessInfo.processInfo.environment["HARNESS_DEBUG"] != nil { print("client state: \(state)") }
            MainActor.assumeIsolated {
                switch state {
                case .ready: ready = true; self?.receiveLoop()
                case .failed, .cancelled: self?.isClosed = true
                case .waiting: self?.isClosed = true   // refused / unreachable
                default: break
                }
            }
        }
        connection.start(queue: .main)
        let deadline = Date().addingTimeInterval(timeout)
        while !ready && !isClosed && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        return ready
    }

    private func receiveLoop() {
        connection.receiveMessage { [weak self] data, context, _, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if error != nil { self.isClosed = true; return }
                let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                if meta?.opcode == .close { self.isClosed = true; return }
                if let data, !data.isEmpty,
                   let envelope = try? WireCodec.decode(ServerMessage.self, from: data) {
                    self.inbox.append(envelope.payload)
                }
                self.receiveLoop()
            }
        }
    }

    func send(_ message: ClientMessage) {
        guard let data = try? WireCodec.encode(message) else { return }
        let context = NWConnection.ContentContext(identifier: "t", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    /// Waits for (and consumes up to) the first inbox message matching `match`.
    func next(timeout: Double = 3, where match: (ServerMessage) -> Bool) async -> ServerMessage? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let index = inbox.firstIndex(where: match) {
                let found = inbox[index]
                inbox.removeFirst(index + 1)
                return found
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    func waitUntilClosed(timeout: Double = 3) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !isClosed && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        return isClosed
    }

    func close() { connection.cancel() }
}

func snapshotMessage(_ m: ServerMessage) -> GameSnapshot? {
    if case .stateSnapshot(let s) = m { return s }
    return nil
}
func rejection(_ m: ServerMessage) -> RejectionReason? {
    if case .rejected(let reason, _) = m { return reason }
    return nil
}

// MARK: - Scenario

@MainActor
func runAll() async {
    // Board: one category with a buzzer clue and a multiple-choice clue.
    let container = try! ModelContainer(
        for: Clue.self, Category.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(container)
    let category = Category(title: "History", displayOrder: 0)
    context.insert(category)
    let buzzerClue = Clue(category: category, question: "Who wrote the first program?", answer: "SECRET-ADA", points: 200)
    let choiceClue = Clue(category: category, question: "Pick one", answer: "SECRET-B", points: 400,
                          isMultipleChoice: true, choiceOptions: ["A", "B", "C", "D"], correctChoiceIndex: 1)
    context.insert(buzzerClue); context.insert(choiceClue)
    try! context.save()

    let session = GameSession(snapshotStore: nil)
    session.loadContent(categories: [category], finalJeopardyClue: nil)
    let pre = session.addPlayer(named: "Host-local")      // a stale "connected" player from disk
    check(pre.isConnected, "precondition: a restored player starts flagged connected")

    let host = MultiplayerHostCoordinator(session: session, makeTransport: { onFailure in
        let transport = LocalBonjourHostTransport(advertisesBonjour: false)
        transport.onListenerFailed = onFailure
        return transport
    })

    section("Hosting")
    await host.startHosting()
    check(host.isHosting && host.listenerError == nil, "hosting starts (error: \(host.listenerError ?? "none"))")
    guard let port = host.listeningPort else { print("no port, aborting"); failures += 1; return }
    check(host.roomCode.count == 4 && host.roomCode.allSatisfy { $0.isUppercase || $0.isNumber }, "room code is 4 uppercase alphanumerics (\(host.roomCode))")
    check(host.roomPIN.count == 4 && host.roomPIN.allSatisfy(\.isNumber), "PIN is 4 digits")
    check(session.player(pre.id)?.isConnected == false, "starting marks restored players offline")
    let code = host.roomCode
    let pin = host.roomPIN

    section("Join validation")
    let intruder = TestClient(port: port)
    check(await intruder.connect(), "client connects over WebSocket")
    intruder.send(.join(roomCode: code, name: "Eve", playerID: nil))
    check(await intruder.next(where: { rejection($0) == .invalidPIN }) != nil, "missing PIN is rejected (.invalidPIN)")
    intruder.send(.join(roomCode: code, name: "Eve", playerID: nil, pin: "xxxx"))
    check(await intruder.next(where: { rejection($0) == .invalidPIN }) != nil, "wrong PIN is rejected (.invalidPIN)")
    intruder.send(.join(roomCode: "ZZZZ", name: "Eve", playerID: nil, pin: pin))
    check(await intruder.next(where: { rejection($0) == .wrongRoom }) != nil, "wrong room code is rejected (.wrongRoom)")
    intruder.send(.buzz(clueID: buzzerClue.id))
    check(await intruder.next(where: { rejection($0) == .notJoined }) != nil, "an unjoined client can't act (.notJoined)")
    check(session.players.count == 1, "no player was created by failed joins")
    intruder.send(.join(roomCode: code, name: "Eve", playerID: nil, pin: "bad1"))
    intruder.send(.join(roomCode: code, name: "Eve", playerID: nil, pin: "bad2"))
    check(await intruder.waitUntilClosed(), "connection is dropped after 5 failed attempts")

    section("Handshake")
    let ann = TestClient(port: port)
    _ = await ann.connect()
    ann.send(.join(roomCode: code.lowercased(), name: "Ann", playerID: nil, pin: pin))
    let annWelcome = await ann.next { if case .welcome = $0 { return true }; return false }
    var annID = UUID()
    if case .welcome(let id, let snap)? = annWelcome {
        annID = id
        check(snap.viewerID == id && snap.roomCode == code, "welcome carries the seat and a snapshot for it")
        let json = String(decoding: try! JSONEncoder().encode(snap), as: UTF8.self)
        check(!json.contains("SECRET"), "welcome snapshot contains no answer text")
    } else { check(false, "join -> welcome") }
    // The welcome IS the first snapshot: nothing identical is sent right after it (step 5 prep).
    let annFirst = await ann.next(timeout: 0.5) { snapshotMessage($0) != nil }
    check(annFirst == nil, "welcome is NOT followed by a duplicate stateSnapshot")
    check(session.player(annID)?.isConnected == true && host.isPlayerConnected(annID), "Ann is seated and connected")

    let ben = TestClient(port: port)
    _ = await ben.connect()
    ben.send(.join(roomCode: code, name: "Ben", playerID: nil, pin: pin))
    var benID = UUID()
    if case .welcome(let id, _)? = await ben.next(where: { if case .welcome = $0 { return true }; return false }) { benID = id }
    check(await ann.next(where: { snapshotMessage($0)?.players.count == 3 }) != nil, "Ann is told when Ben joins (automatic rebroadcast)")

    section("Buzzer: first wins, second queues, wrong answer promotes")
    session.selectClue(buzzerClue)
    check(await ann.next(where: { snapshotMessage($0)?.activeClue?.id == buzzerClue.id }) != nil, "selecting a clue reaches phones with no explicit broadcast call")
    check(await ben.next(where: { snapshotMessage($0)?.buzzerStateByPlayer[benID] == .disabled }) != nil, "buzzers are disabled until the Host opens them")
    ann.send(.buzz(clueID: buzzerClue.id))
    check(await ann.next(where: { rejection($0) == .buzzersClosed }) != nil, "a buzz before opening is rejected (.buzzersClosed)")

    session.openBuzzers()
    check(await ann.next(where: { if case .buzzersOpened = $0 { return true }; return false }) != nil, "buzzersOpened hint reaches Ann")
    check(await ben.next(where: { snapshotMessage($0)?.buzzerStateByPlayer[benID] == .open }) != nil, "Ben's buzzer shows open")

    ann.send(.buzz(clueID: buzzerClue.id))
    check(await ann.next(where: { snapshotMessage($0)?.buzzerStateByPlayer[annID] == .active }) != nil, "Ann buzzes first and is active")
    ben.send(.buzz(clueID: buzzerClue.id))
    let benQueued = await ben.next(where: { snapshotMessage($0)?.buzzerStateByPlayer[benID] == .queued(position: 1) })
    check(benQueued != nil, "Ben buzzes second and is queued at #1")
    if let s = benQueued.flatMap(snapshotMessage) {
        check(s.buzzerStateByPlayer[annID] == .active, "Ben's snapshot still shows Ann on the floor")
    }
    check(session.buzzedPlayerID == annID && session.buzzQueue == [benID], "host state: Ann holds the floor, Ben is queued")

    session.adjustScore(playerID: annID, by: 200)
    session.markBuzzedAnswerWrong()      // host action, no broadcast call
    check(await ben.next(where: { snapshotMessage($0)?.buzzerStateByPlayer[benID] == .active }) != nil, "wrong answer promotes Ben to active")
    check(await ann.next(where: { snapshotMessage($0)?.buzzerStateByPlayer[annID] == .lockedOut }) != nil, "Ann is locked out")

    section("Disconnect and reconnect")
    ann.close()
    try? await Task.sleep(for: .milliseconds(300))
    check(session.player(annID)?.isConnected == false, "unexpected disconnect marks Ann offline")
    check(session.player(annID)?.score == 0, "her score is kept (+$200, then the wrong answer auto-deducted the $200 clue)")
    check(await ben.next(where: { snapshotMessage($0)?.players.first { $0.id == annID }?.isConnected == false }) != nil, "Ben sees Ann go offline")

    let ann2 = TestClient(port: port)
    _ = await ann2.connect()
    ann2.send(.join(roomCode: code, name: "Ann", playerID: annID, pin: pin))
    if case .welcome(let id, let snap)? = await ann2.next(where: { if case .welcome = $0 { return true }; return false }) {
        check(id == annID, "reconnecting with her playerID reclaims the same seat")
        check(snap.players.first { $0.id == annID }?.score == 0, "score survived the reconnect")
        check(snap.buzzerStateByPlayer[annID] == .lockedOut, "lock-out survived the reconnect")
    } else { check(false, "reconnect -> welcome") }
    check(session.players.count == 3 && session.player(annID)?.isConnected == true, "no duplicate player; Ann is online again")

    section("Multiple choice secrecy")
    session.closeActiveClue()
    session.selectClue(choiceClue)
    _ = await ben.next(where: { snapshotMessage($0)?.activeClue?.id == choiceClue.id })
    ann2.send(.submitChoice(clueID: choiceClue.id, choiceIndex: 1))
    let seen = await ben.next(where: { snapshotMessage($0)?.lockedInPlayerIDs.contains(annID) == true })
    check(seen != nil, "Ben sees that Ann locked in")
    if let s = seen.flatMap(snapshotMessage) {
        let json = String(decoding: try! JSONEncoder().encode(s), as: UTF8.self)
        check(s.mySubmittedChoiceIndex == nil && s.revealedAnswer == nil && !json.contains("SECRET"), "...but not what she picked, and no answer")
    }
    session.revealAnswer()
    let revealed = await ben.next(where: { snapshotMessage($0)?.revealedAnswer != nil })
    check(revealed.flatMap(snapshotMessage)?.revealedAnswer?.choiceIndexByPlayer[annID] == 1, "after reveal the pick is public")

    section("PIN change and kick")
    host.regeneratePIN()
    check(host.roomPIN != pin, "regenerating changes the PIN")
    let late = TestClient(port: port)
    _ = await late.connect()
    late.send(.join(roomCode: code, name: "Cal", playerID: nil, pin: pin))
    check(await late.next(where: { rejection($0) == .invalidPIN }) != nil, "the old PIN no longer admits new players")
    late.send(.join(roomCode: code, name: "Cal", playerID: nil, pin: host.roomPIN))
    check(await late.next(where: { if case .welcome = $0 { return true }; return false }) != nil, "the new PIN does")
    check(!(await ben.waitUntilClosed(timeout: 0.3)), "players already seated stay connected after a PIN change")
    host.disconnect(player: benID)
    check(await ben.waitUntilClosed(), "Kick closes Ben's connection")
    try? await Task.sleep(for: .milliseconds(200))
    check(session.player(benID) != nil && session.player(benID)?.isConnected == false, "...his seat stays, offline")

    section("Stop")
    host.stopHosting()
    check(!host.isHosting && host.connectedPlayerIDs.isEmpty, "stopHosting clears the room")
    check(session.players.allSatisfy { !$0.isConnected }, "every player is marked offline")
    check(await ann2.waitUntilClosed(), "open connections are closed")
    let after = TestClient(port: port)
    check(!(await after.connect(timeout: 1.5)), "the listener no longer accepts connections")
    after.close(); late.close(); ben.close(); ann2.close()

    host.stopHosting()   // idempotent
    await host.startHosting()
    check(host.isHosting && host.listeningPort != nil, "hosting can be restarted")
    host.stopHosting()
}

await runAll()
await runClientChecks()
await runScoringChecks()
await runTransportChecks()
print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
