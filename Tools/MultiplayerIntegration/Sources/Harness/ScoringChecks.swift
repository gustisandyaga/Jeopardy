//
//  ScoringChecks.swift: automatic scoring, Host-controlled Daily Double and board control.
//
//  Part 1 drives the real `GameSession` directly (the Host's own intents and the messages a
//  phone would send, through `handleClientMessage`): Wrong/Next deducts, Reveal awards, Hide
//  Answer takes it back, multiple choice is +/- per pick, Final is never auto-scored, Daily Double
//  assignment bounds and wager, board control, Reset Board, and the persisted round-trip.
//
//  Part 2 puts two REAL phone stores on the real Host stack and checks what each one SEES for a
//  Daily Double (assigned: active with the wager; other: locked with the name and amount) and for
//  board control, and that the phone blocks (and the Host refuses) the wrong player.
//

import Foundation
import SwiftData
import JeopardyKit

@MainActor
func runScoringChecks() async {
    let container = try! ModelContainer(
        for: Clue.self, Category.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(container)
    let category = Category(title: "Mixed", displayOrder: 0)
    context.insert(category)
    let b1 = Clue(category: category, question: "First?", answer: "A1", points: 200)
    let b2 = Clue(category: category, question: "Second?", answer: "A2", points: 400)
    let mc = Clue(category: category, question: "Pick", answer: "B", points: 600,
                  isMultipleChoice: true, choiceOptions: ["A", "B", "C", "D"], correctChoiceIndex: 1)
    let big = Clue(category: category, question: "Biggest", answer: "A3", points: 1000)
    let ddBuzzer = Clue(category: category, question: "DD free", answer: "A4", points: 800, isDailyDouble: true)
    let ddChoice = Clue(category: category, question: "DD pick", answer: "C", points: 800, isDailyDouble: true,
                        isMultipleChoice: true, choiceOptions: ["A", "B", "C"], correctChoiceIndex: 2)
    let finalClue = Clue(category: nil, question: "Final?", answer: "F", points: 0, isFinalJeopardy: true)
    for c in [b1, b2, mc, big, ddBuzzer, ddChoice, finalClue] { context.insert(c) }
    try! context.save()

    let store = SessionSnapshotStore(url: FileManager.default.temporaryDirectory
        .appendingPathComponent("jeopardy-scoring-\(UUID().uuidString).json"))
    let session = GameSession(snapshotStore: store)
    session.loadContent(categories: [category], finalJeopardyClue: finalClue)
    let ann = session.addPlayer(named: "Ann").id
    let ben = session.addPlayer(named: "Ben").id
    let cal = session.addPlayer(named: "Cal").id
    func score(_ id: UUID) -> Int { session.player(id)?.score ?? .min }
    func scores() -> [Int] { [ann, ben, cal].map(score) }
    func buzz(_ id: UUID, _ clue: Clue) -> RejectionReason? {
        session.handleClientMessage(.buzz(clueID: clue.id), from: id).compactMap(rejection).first
    }
    func choose(_ id: UUID, _ index: Int, _ clue: Clue) -> RejectionReason? {
        session.handleClientMessage(.submitChoice(clueID: clue.id, choiceIndex: index), from: id).compactMap(rejection).first
    }

    section("Scoring: Wrong / Next deducts and promotes")
    check(session.boardControllerPlayerID == nil, "nobody has board control at the start")
    session.selectClue(b1)
    session.openBuzzers()
    _ = buzz(ann, b1); _ = buzz(ben, b1)
    session.markBuzzedAnswerWrong()
    check(scores() == [-200, 0, 0], "Wrong takes the clue value ($200) off Ann")
    check(session.lockedOutPlayerIDs.contains(ann) && session.buzzedPlayerID == ben, "...locks her out and promotes Ben")
    session.markBuzzedAnswerWrong()
    check(scores() == [-200, -200, 0] && session.buzzedPlayerID == nil, "Ben misses too: -$200, and the floor is empty (nil)")
    session.revealAnswer()
    check(scores() == [-200, -200, 0] && session.boardControllerPlayerID == nil, "Reveal with nobody on the floor awards nothing and gives no control")
    session.hideAnswer()
    session.resetBuzzers()
    check(scores() == [0, 0, 0], "Reset Buzzers refunds both penalties")

    section("Scoring: Reveal awards the player on the floor + board control")
    session.openBuzzers()
    _ = buzz(ann, b1); _ = buzz(ben, b1)
    session.revealAnswer()
    check(scores() == [200, 0, 0] && session.boardControllerPlayerID == ann, "Ann (on the floor) gets +$200 and board control")
    session.revealAnswer()
    check(scores() == [200, 0, 0], "revealing twice scores once")
    session.hideAnswer()
    check(scores() == [0, 0, 0] && session.boardControllerPlayerID == nil && session.buzzedPlayerID == ann && session.buzzQueue == [ben],
          "Hide Answer undoes the award, the control and keeps the floor")
    session.revealAnswer()
    check(scores() == [200, 0, 0] && session.boardControllerPlayerID == ann, "revealing again re-awards")
    session.closeActiveClue()

    section("Scoring: unlock refunds; manual +/- still works")
    session.selectClue(b2)
    session.openBuzzers()
    _ = buzz(ben, b2)
    session.markBuzzedAnswerWrong()
    check(scores() == [200, -400, 0], "Ben is -$400 on the $400 clue")
    session.unlockPlayer(ben)
    check(scores() == [200, 0, 0] && !session.lockedOutPlayerIDs.contains(ben), "Unlock refunds the penalty")
    session.adjustScore(playerID: cal, by: 50)
    check(score(cal) == 50, "the manual +/- buttons still adjust by hand")
    session.adjustScore(playerID: cal, by: -50)
    session.closeActiveClue()

    section("Scoring: multiple choice is +/- per pick")
    session.selectClue(mc)
    _ = choose(ann, 1, mc); _ = choose(ben, 0, mc)
    session.revealAnswer()
    check(scores() == [800, -600, 0], "correct pick +$600, wrong pick -$600, no pick unchanged")
    check(session.boardControllerPlayerID == ann, "multiple choice doesn't move board control")
    session.hideAnswer()
    check(scores() == [200, 0, 0], "Hide Answer reverses every pick")
    session.closeActiveClue()

    section("Scoring: Final Jeopardy is not auto-scored")
    session.selectClue(finalClue)
    session.revealAnswer()
    check(scores() == [200, 0, 0], "revealing Final changes no score")
    session.closeActiveClue()

    section("Daily Double: Host assigns player and wager (buzzer clue)")
    session.setScore(playerID: ben, to: 3000)
    check(session.dailyDoubleWagerRange(for: ann) == 5...1000, "Ann ($200): $5...highest board value ($1000)")
    check(session.dailyDoubleWagerRange(for: ben) == 5...3000, "Ben ($3000): $5...his score")
    session.selectClue(ddBuzzer)
    check(session.openBuzzers() == false && !session.buzzersOpen, "Open Buzzers is refused on a Daily Double")
    check(buzz(cal, ddBuzzer) == .wrongPhase, "a phone buzz on a Daily Double is refused")
    check(session.assignDailyDouble(playerID: ann, wager: 4) == false, "a $4 wager is refused (minimum $5)")
    check(session.assignDailyDouble(playerID: ann, wager: 1001) == false, "$1001 is refused for Ann (above the board max and her score)")
    check(session.dailyDoublePlayerID == nil, "...and nothing was assigned")
    check(session.assignDailyDouble(playerID: ann, wager: 500), "$500 for Ann is accepted")
    let snapForBen = session.makeSnapshot(roomCode: "T", for: ben)
    check(snapForBen.dailyDoublePlayerID == ann && snapForBen.dailyDoubleWager == 500, "every snapshot carries the player and the wager")
    check(snapForBen.buzzerStateByPlayer[ann] == .active && snapForBen.buzzerStateByPlayer[ben] == .disabled, "Ann holds the floor; Ben's buzzer is closed")
    session.markBuzzedAnswerWrong()
    check(score(ann) == -300, "wrong costs the wager ($500), not the clue value ($800)")
    session.resetBuzzers()
    check(score(ann) == 200 && session.buzzedPlayerID == ann, "Reset Buzzers refunds and puts Ann back on the floor")
    session.revealAnswer()
    check(score(ann) == 700 && session.boardControllerPlayerID == ann, "Reveal awards the wager (+$500)")
    session.hideAnswer()
    check(score(ann) == 200, "Hide Answer takes it back")
    check(session.assignDailyDouble(playerID: ben, wager: 300) && session.dailyDoublePlayerID == ben && session.buzzedPlayerID == ben,
          "the Host can re-assign: the floor moves to Ben at $300")
    session.clearDailyDouble()
    check(session.dailyDoublePlayerID == nil && session.dailyDoubleWager == nil && session.buzzedPlayerID == nil, "Clear takes the assignment back")
    session.closeActiveClue()
    check(session.dailyDoublePlayerID == nil, "closing the clue clears the assignment")

    section("Daily Double: multiple choice")
    session.selectClue(ddChoice)
    check(choose(ann, 2, ddChoice) == .wrongPhase, "before assignment nobody can pick")
    check(session.assignDailyDouble(playerID: cal, wager: 100), "Cal is assigned at $100")
    check(choose(ann, 2, ddChoice) == .wrongPhase, "another player's pick is refused")
    check(choose(cal, 2, ddChoice) == nil, "the assigned player's pick is accepted")
    session.revealAnswer()
    check(score(cal) == 100 && session.boardControllerPlayerID == cal, "a correct DD pick awards the wager and gives control")
    session.hideAnswer()
    check(choose(cal, 0, ddChoice) == nil, "(changing the pick)")
    session.revealAnswer()
    check(score(cal) == -100 && session.boardControllerPlayerID == ann, "a wrong DD pick costs the wager; control returns to whoever had it")
    session.closeActiveClue()

    section("Board control: override, reset and persistence")
    session.setBoardController(ben)
    check(session.boardControllerPlayerID == ben && session.makeSnapshot(roomCode: "T", for: cal).boardControllerPlayerID == ben,
          "the Host can give control to Ben; phones see it")
    session.saveNow()
    let reopened = GameSession(snapshotStore: store)
    reopened.loadContent(categories: [category], finalJeopardyClue: finalClue)
    reopened.restoreSnapshot(validClueIDs: Set([b1, b2, mc, big, ddBuzzer, ddChoice, finalClue].map(\.id)))
    check(reopened.boardControllerPlayerID == ben, "board control survives a relaunch")
    session.removePlayer(ben)
    check(session.boardControllerPlayerID == nil, "removing the controller clears control")
    session.setBoardController(ann)
    session.resetForNewBoard()
    check(session.boardControllerPlayerID == nil, "Reset Board clears board control")
    check(session.players.count == 2, "...and keeps the players")
    try? FileManager.default.removeItem(at: store.url)

    // MARK: Phones

    section("Phones: Daily Double roles and board control on the wire")
    let wireSession = GameSession(snapshotStore: nil)
    wireSession.loadContent(categories: [category], finalJeopardyClue: finalClue)
    let host = MultiplayerHostCoordinator(session: wireSession, makeTransport: { onFailure in
        let transport = LocalBonjourHostTransport(advertisesBonjour: false)
        transport.onListenerFailed = onFailure
        return transport
    })
    await host.startHosting()
    guard let port = host.listeningPort else { print("no port, aborting"); failures += 1; return }
    let suite = "jeopardy-scoring-\(UUID().uuidString)"
    let ads = UserDefaults(suiteName: suite + "-a")!, bds = UserDefaults(suiteName: suite + "-b")!
    let pa = makeStore(ads), pb = makeStore(bds)
    pa.join(target(port, code: host.roomCode, pin: host.roomPIN, name: "Ann"))
    pb.join(target(port, code: host.roomCode, pin: host.roomPIN, name: "Ben"))
    check(await waitUntil { pa.connectionState == .connected && pb.connectionState == .connected && pa.snapshot?.players.count == 2 }, "two phones joined")
    let wa = pa.playerID!, wb = pb.playerID!

    check(pa.dailyDoubleRole == .none && !pa.iHaveBoardControl && pa.boardControllerName == nil, "no control and no Daily Double at the start")
    wireSession.setBoardController(wa)
    check(await waitUntil { pa.iHaveBoardControl && !pb.iHaveBoardControl && pb.boardControllerName == "Ann" }, "Ann's phone: \"your turn\"; Ben's phone: \"Ann picks\"")

    wireSession.selectClue(ddBuzzer)
    check(await waitUntil { pa.activeClueIsDailyDouble && pa.dailyDoubleRole == .waitingForHost && pb.dailyDoubleRole == .waitingForHost },
          "before assignment both phones wait for the Host")
    check(pb.buzz() == .ignored, "...and a buzz is ignored (no early-tap penalty)")
    wireSession.assignDailyDouble(playerID: wa, wager: 500)
    check(await waitUntil { pa.dailyDoubleRole == .you(wager: 500) && pa.myBuzzerState == .active }, "assigned phone: \"you\" with $500 and an active buzzer (You're Up)")
    check(await waitUntil { pb.dailyDoubleRole == .other(name: "Ann", wager: 500) && pb.myBuzzerState == .disabled }, "other phone: locked, \"Ann is answering for $500\"")
    check(pb.buzz() == .ignored && wireSession.buzzedPlayerID == wa, "the other phone can't take the floor")
    wireSession.markBuzzedAnswerWrong()
    check(await waitUntil { pa.me?.score == -500 }, "after Wrong, Ann's phone shows the $500 deduction")
    wireSession.closeActiveClue()
    check(await waitUntil { pa.dailyDoubleRole == .none && pb.dailyDoubleRole == .none }, "the roles clear with the clue")

    wireSession.selectClue(ddChoice)
    wireSession.assignDailyDouble(playerID: wb, wager: 200)
    check(await waitUntil { pb.dailyDoubleRole == .you(wager: 200) && pa.dailyDoubleRole == .other(name: "Ben", wager: 200) }, "multiple-choice DD: roles reach both phones")
    pa.submitChoice(2)
    try? await Task.sleep(for: .milliseconds(150))
    check(pa.optimisticChoice == nil && wireSession.submittedChoicesByPlayer[wa] == nil && !pa.canUseFiftyFifty, "the locked phone sends nothing and has no 50:50")
    pb.submitChoice(2)
    check(await waitUntil { wireSession.submittedChoicesByPlayer[wb] == 2 }, "the assigned phone's pick reaches the Host")
    wireSession.revealAnswer()
    check(await waitUntil { pb.me?.score == 200 && pb.iHaveBoardControl && pa.boardControllerName == "Ben" }, "reveal: Ben +$200, and control moves to him on both phones")
    check(pb.wagerRequest == nil, "no phone-side wager exists for a Daily Double")

    pa.leave(); pb.leave()
    host.stopHosting()
    ads.removePersistentDomain(forName: suite + "-a"); bds.removePersistentDomain(forName: suite + "-b")
}
