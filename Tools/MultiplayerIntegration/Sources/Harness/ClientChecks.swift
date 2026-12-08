//
//  ClientChecks.swift: the phone side of the wire.
//
//  The REAL iOS `LocalBonjourClientTransport` + `PlayerSessionStore` (symlinked from
//  JeopardyCompanion/Services) against the REAL host stack (LocalBonjourHostTransport +
//  MultiplayerHostCoordinator + GameSession): join -> stateSnapshot -> buzz ->
//  submitChoice / submitFinalAnswer -> submitWager, plus PIN rejection, seat reclaim
//  after a drop, and Practice Mode. The host advertises over Bonjour here so
//  the last section can find it with the phone's `LocalBonjourHostBrowser` and
//  connect through the Bonjour service endpoint (skipped, not failed, if this machine
//  won't show it a service, e.g. Local Network access is denied to the terminal).
//

import Foundation
import Network
import SwiftData
import JeopardyKit

/// Polls the main actor until `condition` holds.
@MainActor
func waitUntil(_ timeout: Double = 3, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@MainActor
func makeStore(_ defaults: UserDefaults) -> PlayerSessionStore {
    PlayerSessionStore(defaults: defaults)   // the real LocalBonjourClientTransport
}

@MainActor
func target(_ port: UInt16, code: String, pin: String, name: String) -> PlayerSessionStore.Target {
    .init(endpoint: .url(URL(string: "ws://127.0.0.1:\(port)")!), hostName: "Harness",
          roomCode: code, pin: pin, name: name)
}

@MainActor
func runClientChecks() async {
    // MARK: Fixture

    let container = try! ModelContainer(
        for: Clue.self, Category.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(container)
    let category = Category(title: "History", displayOrder: 0)
    context.insert(category)
    let buzzerClue = Clue(category: category, question: "Who wrote the first program?", answer: "SECRET-ADA", points: 200)
    let choiceClue = Clue(category: category, question: "Pick one", answer: "SECRET-B", points: 400,
                          isMultipleChoice: true, choiceOptions: ["A", "B", "C", "D"], correctChoiceIndex: 1)
    let finalClue = Clue(category: nil, question: "Final question?", answer: "SECRET-FINAL", points: 0, isFinalJeopardy: true)
    context.insert(buzzerClue); context.insert(choiceClue); context.insert(finalClue)
    try! context.save()

    let session = GameSession(snapshotStore: nil)
    session.loadContent(categories: [category], finalJeopardyClue: finalClue)
    let host = MultiplayerHostCoordinator(session: session, makeTransport: { onFailure in
        let transport = LocalBonjourHostTransport(advertisesBonjour: true)
        transport.onListenerFailed = onFailure
        return transport
    })
    await host.startHosting()
    guard let port = host.listeningPort else { print("no port, aborting client checks"); failures += 1; return }
    let code = host.roomCode, pin = host.roomPIN

    let suite = "jeopardy-harness-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    // MARK: Bonjour (first, while the first advertisement is fresh: stopping and restarting a
    // service of the same name inside one process makes later discovery unreliable)

    section("Bonjour discovery -> service-endpoint connection (best effort)")
    let browser = LocalBonjourHostBrowser()
    browser.start()
    let found = await waitUntil(15) { browser.hosts.contains { $0.roomCode == code } }
    if found, let discovered = browser.hosts.first(where: { $0.roomCode == code }) {
        check(discovered.protocolVersion == WireProtocol.currentVersion && !discovered.isIncompatible, "discovered \"\(discovered.name)\" with roomCode and protocolVersion from the TXT record")
        let viaBonjour = makeStore(UserDefaults(suiteName: suite + "-bonjour")!)
        viaBonjour.join(host: discovered, name: "Zed", pin: pin)
        check(await waitUntil(8) { viaBonjour.connectionState == .connected && viaBonjour.snapshot?.roomCode == code },
              "joined through the Bonjour service endpoint (WebSocket over a .service endpoint)")
        if let zed = viaBonjour.playerID { session.removePlayer(zed) }
        viaBonjour.leave()
        UserDefaults(suiteName: suite + "-bonjour")!.removePersistentDomain(forName: suite + "-bonjour")
    } else {
        print("  skip Bonjour: no matching service seen within 15 s (browser problem: \(browser.problem ?? "none"); saw \(browser.hosts.map { "\($0.name)/\($0.roomCode ?? "-")" }), wanted room \(code)). Not counted as a failure; confirm on a real network.")
    }
    browser.stop()
    check(await waitUntil { session.players.isEmpty }, "(the Bonjour test player is gone)")

    // MARK: Join

    section("Phone: join -> welcome -> stateSnapshot")
    let cleo = makeStore(defaults)
    cleo.join(target(port, code: code, pin: pin, name: "Cleo"))
    check(await waitUntil { cleo.connectionState == .connected && cleo.snapshot != nil }, "join reaches .connected with a snapshot")
    check(cleo.snapshot?.roomCode == code && cleo.snapshot?.viewerID == cleo.playerID, "snapshot is this player's, in the Host's room")
    check(cleo.playerID != nil && defaults.string(forKey: "companion.playerID") == cleo.playerID?.uuidString, "playerID and name are saved for seat reclaim")
    check(defaults.string(forKey: "companion.playerName") == "Cleo", "player name is saved")
    check(session.players.count == 1 && session.players.first?.name == "Cleo" && host.isPlayerConnected(cleo.playerID!), "the Host seated Cleo")
    check(cleo.snapshot?.phase == .board && cleo.me?.score == 0 && cleo.rank == 1, "board phase, score $0, rank 1")
    check(cleo.isInRoom && cleo.isLive, "store reports in-room and live (the app keeps the screen awake on this)")
    let cleoSeat = cleo.playerID!

    section("Phone: join failures")
    let bad = makeStore(UserDefaults(suiteName: suite + "-bad")!)
    bad.join(target(port, code: code, pin: "0000" == pin ? "1111" : "0000", name: "Eve"))
    check(await waitUntil { bad.joinFailure?.reason == .invalidPIN }, "wrong PIN -> .invalidPIN")
    check(bad.joinFailure?.isPINProblem == true && !bad.isInRoom, "...flagged as a PIN problem, store not in a room")
    if case .failed = bad.connectionState { check(true, "...state is .failed") } else { check(false, "...state is .failed") }
    bad.join(target(port, code: "ZZZZ", pin: pin, name: "Eve"))
    check(await waitUntil { bad.joinFailure?.reason == .wrongRoom }, "wrong room -> .wrongRoom")
    bad.join(target(9, code: code, pin: pin, name: "Eve"))   // nothing listens on port 9
    check(await waitUntil(10) { bad.joinFailure != nil && bad.joinFailure?.reason == nil }, "unreachable Host -> a plain-language network failure")
    check(session.players.count == 1, "failed joins created no players")
    UserDefaults(suiteName: suite + "-bad")!.removePersistentDomain(forName: suite + "-bad")

    // MARK: Buzzer

    section("Phone: buzz")
    let dan = makeStore(UserDefaults(suiteName: suite + "-dan")!)
    dan.join(target(port, code: code, pin: pin, name: "Dan"))
    check(await waitUntil { dan.connectionState == .connected && cleo.snapshot?.players.count == 2 }, "second phone joins; first is told")

    session.selectClue(buzzerClue)
    check(await waitUntil { cleo.snapshot?.activeClue?.id == buzzerClue.id && cleo.myBuzzerState == .disabled }, "clue reaches the phone; buzzer is disabled")
    let base = ContinuousClock.now
    check(cleo.buzz(now: base) == .tooEarly, "a press while disabled is .tooEarly (nothing sent)")
    check(session.buzzedPlayerID == nil, "...and the Host saw nothing")
    session.openBuzzers()
    check(await waitUntil { cleo.myBuzzerState == .open && dan.myBuzzerState == .open }, "buzzers open on both phones")
    check(cleo.buzz(now: base + .milliseconds(100)) == .cooldown && session.buzzedPlayerID == nil, "within 250 ms of an early tap the buzz is held back (.cooldown)")
    check(cleo.buzz(now: base + .milliseconds(300)) == .sent, "after the cooldown the buzz is sent")
    check(await waitUntil { session.buzzedPlayerID == cleoSeat && cleo.myBuzzerState == .active }, "Host: Cleo has the floor; phone shows .active")
    check(cleo.buzz() == .ignored, "a second press while active is ignored")
    _ = dan.buzz()
    check(await waitUntil { dan.myBuzzerState == .queued(position: 1) }, "Dan's later buzz queues at #1")
    session.markBuzzedAnswerWrong()
    check(await waitUntil { cleo.myBuzzerState == .lockedOut && dan.myBuzzerState == .active }, "wrong answer: Cleo locked out, Dan promoted")
    check(cleo.buzz() == .ignored, "a locked-out press is ignored")

    session.revealAnswer()
    check(await waitUntil { cleo.snapshot?.phase == .answerRevealed && cleo.snapshot?.revealedAnswer?.answer == "SECRET-ADA" }, "reveal delivers the answer")
    session.setScore(playerID: cleoSeat, to: 200)
    check(await waitUntil { cleo.scoreDelta == 200 }, "score delta since the clue appeared is +$200")

    // MARK: Multiple choice

    section("Phone: multiple choice, 50:50")
    session.closeActiveClue()
    session.selectClue(choiceClue)
    session.setScore(playerID: cleoSeat, to: 800)
    check(await waitUntil { cleo.snapshot?.activeClue?.interactionMode == .multipleChoice }, "choice clue shows as multipleChoice")
    check(cleo.canUseFiftyFifty, "50:50 is available before picking")
    cleo.useFiftyFifty()
    check(await waitUntil { (cleo.snapshot?.activeClue?.eliminatedChoiceIndices.count ?? 0) == 2 && cleo.me?.usedFiftyFifty == true }, "50:50 removes two options and is marked used")
    check(!cleo.canUseFiftyFifty, "...and can't be used twice")
    let gone = cleo.snapshot?.activeClue?.eliminatedChoiceIndices ?? []
    check(!gone.contains(1), "the correct option is never removed")
    let keep = (0..<4).filter { !gone.contains($0) }   // the two options still standing
    cleo.submitChoice(keep[0])
    check(cleo.optimisticChoice == keep[0], "the tap shows immediately (optimistic)")
    check(await waitUntil { session.submittedChoicesByPlayer[cleoSeat] == keep[0] && cleo.snapshot?.mySubmittedChoiceIndex == keep[0] && cleo.optimisticChoice == nil },
          "submitChoice reaches the Host and the snapshot confirms it")
    cleo.submitChoice(keep[1])
    check(await waitUntil { session.submittedChoicesByPlayer[cleoSeat] == keep[1] && cleo.snapshot?.mySubmittedChoiceIndex == keep[1] }, "a pick can be changed")
    cleo.submitChoice(gone.first ?? 99)
    try? await Task.sleep(for: .milliseconds(150))
    check(cleo.optimisticChoice == nil && session.submittedChoicesByPlayer[cleoSeat] == keep[1], "a removed option can't be picked (nothing sent)")
    check(dan.snapshot?.activeClue?.eliminatedChoiceIndices.isEmpty == true, "Dan's 50:50 view is untouched by Cleo's")
    let cleoPicked = session.submittedChoicesByPlayer[cleoSeat]
    session.revealAnswer()
    check(await waitUntil { cleo.snapshot?.revealedAnswer?.correctChoiceIndex == 1 }, "reveal sends the correct option")
    check(session.player(cleoSeat)?.score == (cleoPicked == 1 ? 1200 : 400), "reveal auto-scored Cleo's pick (±$400)")
    session.setScore(playerID: cleoSeat, to: 800)   // back to a known balance for the Final checks
    check(cleo.submitWager(10) == false, "no wager is open during a normal clue")

    // MARK: Final Jeopardy

    section("Phone: Final Jeopardy wager and answer")
    session.closeActiveClue()
    session.selectClue(finalClue)
    check(await waitUntil { cleo.snapshot?.activeClue?.interactionMode == .finalJeopardyWager }, "wagering step reaches the phone")
    check(cleo.snapshot?.activeClue?.question.isEmpty == true, "the Final question is not sent during wagering")
    let request = cleo.wagerRequest
    check(request?.kind == .finalJeopardy && request?.range == 0...800, "wager range is $0...score ($800)")
    check(cleo.submitWager(801) == false && cleo.submitWager(-1) == false, "out-of-range wagers are refused locally")
    check(cleo.submitWager(300), "a valid wager is sent")
    check(await waitUntil { session.player(cleoSeat)?.finalWager == 300 && cleo.me?.finalWager == 300 }, "submitWager reaches the Host; Cleo sees her own wager")
    check(dan.me?.finalWager == nil && dan.snapshot?.players.first { $0.id == cleoSeat }?.finalWager == nil, "Dan can't see Cleo's wager")
    check(cleo.submitWager(450), "the wager can be changed before the Host moves on")
    check(await waitUntil { session.player(cleoSeat)?.finalWager == 450 }, "...and the Host has the new amount")
    check(await waitUntil { cleo.snapshot?.lockedInPlayerIDs.contains(cleoSeat) == true }, "Cleo shows as locked in")

    session.beginFinalJeopardyAnswering()
    check(await waitUntil { cleo.snapshot?.activeClue?.interactionMode == .finalJeopardyAnswer && cleo.snapshot?.activeClue?.question == "Final question?" }, "answering step shows the clue")
    check(cleo.wagerRequest == nil, "no wager once answering has started")
    check(cleo.submitFinalAnswer(text: "   ") == false, "an empty answer is refused locally")
    check(cleo.submitFinalAnswer(text: "  Budapest  "), "a free-text answer is sent (trimmed)")
    check(await waitUntil { session.player(cleoSeat)?.finalTextAnswer == "Budapest" }, "submitFinalAnswer(text:) reaches the Host")
    check(await waitUntil { dan.snapshot?.players.first { $0.id == cleoSeat }?.finalTextAnswer == nil }, "Dan can't see the answer")
    finalClue.isMultipleChoice = true
    finalClue.choiceOptions = ["Vienna", "Budapest", "Belgrade"]
    finalClue.correctChoiceIndex = 1
    check(await waitUntil { cleo.snapshot?.activeClue?.choices.count == 3 }, "(the clue now has choices)")
    cleo.submitFinalAnswer(choiceIndex: 1)
    check(await waitUntil { session.player(cleoSeat)?.finalSelectedChoiceIndex == 1 && session.player(cleoSeat)?.finalTextAnswer == nil },
          "submitFinalAnswer(choiceIndex:) reaches the Host and replaces the text")

    // MARK: Drop and reclaim

    section("Phone: drop and seat reclaim")
    host.disconnect(player: cleoSeat)   // what the Host's "Kick" does
    check(await waitUntil { if case .reconnecting = cleo.connectionState { return true }; return false } || cleo.connectionState == .connected, "the phone notices the drop")
    check(await waitUntil(6) { cleo.connectionState == .connected && host.isPlayerConnected(cleoSeat) }, "it reconnects by itself")
    check(cleo.playerID == cleoSeat && session.players.count == 2, "same seat, no duplicate player")
    check(cleo.me?.score == 800 && session.player(cleoSeat)?.finalWager == 450, "score and wager survived the drop")

    let relaunched = makeStore(defaults)   // same saved identity, as after an app relaunch
    check(relaunched.playerID == cleoSeat && relaunched.playerName == "Cleo", "a relaunched app remembers its seat and name")
    cleo.leave()
    check(cleo.connectionState == .idle && cleo.snapshot == nil && cleo.playerID == cleoSeat, "leave() ends the session but keeps the saved seat")
    check(await waitUntil { !host.isPlayerConnected(cleoSeat) }, "the Host sees Cleo go offline (seat kept)")
    relaunched.join(target(port, code: code, pin: pin, name: "Cleo"))
    check(await waitUntil { relaunched.connectionState == .connected }, "a relaunched phone rejoins")
    check(relaunched.playerID == cleoSeat && session.players.count == 2 && relaunched.me?.score == 800, "...and gets its old seat and score back")

    // MARK: Game over, host stop

    section("Phone: game over and Host stop")
    session.endGame()
    check(await waitUntil { relaunched.snapshot?.phase == .finished && relaunched.finalPlayers?.count == 2 }, "gameEnded and the finished phase reach the phone")
    host.stopHosting()
    check(await waitUntil(5) { if case .reconnecting = relaunched.connectionState { return true }; return false }, "Host stops: the phone shows .reconnecting, not a dead screen")
    relaunched.leave(); dan.leave()
    UserDefaults(suiteName: suite + "-dan")!.removePersistentDomain(forName: suite + "-dan")

    // MARK: Practice

    section("Practice / Demo Mode")
    let practiceDefaults = UserDefaults(suiteName: suite + "-practice")!
    let solo = makeStore(practiceDefaults)
    solo.startPractice()
    check(await waitUntil { solo.connectionState == .connected && solo.snapshot?.roomCode == PracticeHost.roomCode }, "practice connects with no network")
    check(solo.isPractice && solo.playerID == nil && practiceDefaults.string(forKey: "companion.playerID") == nil, "practice never saves a seat")
    let practice = solo.practice!
    practice.apply(.buzzerWaiting)
    check(await waitUntil { solo.snapshot?.activeClue != nil && solo.myBuzzerState == .disabled }, "scene: buzzer disabled")
    check(solo.buzz(now: base) == .tooEarly, "practice: early tap")
    practice.apply(.buzzerOpen)
    check(await waitUntil { solo.myBuzzerState == .open }, "scene: buzzer open")
    check(solo.buzz(now: base + .seconds(1)) == .sent, "practice: buzz sent")
    check(await waitUntil { solo.myBuzzerState == .active }, "practice: the demo Host gives you the floor")
    for (scene, expected) in [(PracticeHost.Scenario.queued, PlayerBuzzerState.queued(position: 2)), (.lockedOut, .lockedOut), (.youreUp, .active)] {
        practice.apply(scene)
        check(await waitUntil { solo.myBuzzerState == expected }, "scene \(scene.rawValue): \(expected)")
    }
    practice.apply(.multipleChoice)
    check(await waitUntil { solo.snapshot?.activeClue?.interactionMode == .multipleChoice }, "scene: multiple choice")
    solo.useFiftyFifty()
    check(await waitUntil { solo.snapshot?.activeClue?.eliminatedChoiceIndices.count == 2 }, "practice: 50:50 crosses out two")
    let standing = (0..<4).filter { !(solo.snapshot?.activeClue?.eliminatedChoiceIndices.contains($0) ?? false) }
    solo.submitChoice(standing[0])
    check(await waitUntil { solo.snapshot?.mySubmittedChoiceIndex == standing[0] }, "practice: pick recorded")
    check(!solo.canUseFiftyFifty, "practice: 50:50 is closed once you've picked (as on the real Host)")
    practice.apply(.dailyDoubleYou)
    check(await waitUntil { solo.dailyDoubleRole == .you(wager: 500) && solo.myBuzzerState == .active }, "scene: Daily Double, you answer ($500, active)")
    check(solo.activeClueIsDailyDouble && solo.wagerRequest == nil, "the clue is a Daily Double and the phone asks for no wager")
    practice.apply(.dailyDoubleOther)
    check(await waitUntil { solo.dailyDoubleRole == .other(name: "Ava", wager: 500) }, "scene: Daily Double, Ava answers (locked)")
    check(solo.buzz(now: base + .seconds(2)) == .ignored, "practice: a locked Daily Double ignores the buzz")
    practice.apply(.dailyDoubleWaiting)
    check(await waitUntil { solo.dailyDoubleRole == .waitingForHost }, "scene: Daily Double, Host hasn't picked yet")
    practice.apply(.boardYourTurn)
    check(await waitUntil { solo.iHaveBoardControl && solo.snapshot?.phase == .board }, "scene: your turn to pick a clue")
    practice.apply(.board)
    check(await waitUntil { !solo.iHaveBoardControl && solo.boardControllerName == "Ava" }, "scene: Ava picks the next clue")
    practice.apply(.finalWager)
    check(await waitUntil { solo.wagerRequest?.kind == .finalJeopardy && solo.wagerRequest?.range == 0...800 }, "scene: Final wager $0...$800")
    practice.apply(.finalAnswerChoices)
    check(await waitUntil { solo.snapshot?.activeClue?.choices.count == 4 }, "scene: Final with choices")
    solo.submitFinalAnswer(choiceIndex: 1)
    check(await waitUntil { solo.me?.finalSelectedChoiceIndex == 1 }, "practice: Final pick recorded")
    practice.apply(.finalAnswerText)
    check(await waitUntil { solo.snapshot?.activeClue?.choices.isEmpty == true && solo.snapshot?.phase == .finalJeopardy }, "scene: Final, free text")
    check(solo.submitFinalAnswer(text: "Budapest"), "practice: Final text answer")
    practice.apply(.mcReveal)
    check(await waitUntil { solo.snapshot?.revealedAnswer?.correctChoiceIndex == 1 && solo.scoreDelta == 400 }, "scene: reveal with a +$400 delta")
    practice.apply(.finalReveal)
    check(await waitUntil { solo.me?.finalResult == .correct && solo.scoreDelta == 500 }, "scene: Final result, +$500")
    practice.apply(.podium)
    check(await waitUntil { solo.snapshot?.phase == .finished && solo.finalPlayers?.count == 4 }, "scene: podium")
    solo.leave()
    check(!solo.isPractice && solo.practice == nil && solo.snapshot == nil, "leaving practice clears it")
    practiceDefaults.removePersistentDomain(forName: suite + "-practice")

    host.stopHosting()
}
