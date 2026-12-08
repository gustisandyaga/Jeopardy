//
//  TransportChecks.swift: step-5 prep, bandwidth and keepalive.
//
//  Part 1 (real LAN stack): a clue's thumbnail goes to a connection once, repeat snapshots of the
//  same clue omit it (`hasImage` stays true), a new clue / changed image / new connection gets it
//  again; the welcome IS the first snapshot (no duplicate right after); the phone store keeps the
//  image across the omitted snapshots.
//
//  Part 2 (fake transports): who owns keepalive. `.application` transports get the Host's ping and
//  the silence timeout (Host) / the watchdog (phone); `.transport` transports get neither, so a relay
//  can answer "ping" itself (Durable Object auto-response) without app-level frames. Practice is
//  `.transport` (an idle Practice screen used to be dropped after 25 s).
//

import Foundation
import CoreGraphics
import ImageIO
import SwiftData
import Network
import JeopardyKit

// MARK: - Fixtures

private func pngData(red: CGFloat, green: CGFloat, blue: CGFloat, size: Int = 600) -> Data {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    context.setFillColor(CGColor(red: 1 - red, green: 1 - green, blue: 1 - blue, alpha: 1))
    context.fill(CGRect(x: size / 4, y: size / 4, width: size / 2, height: size / 2))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

/// A Host transport that records what the coordinator does, and lets a test play the phone.
@MainActor
final class FakeHostTransport: HostTransport {
    let events: AsyncStream<HostTransportEvent>
    private let continuation: AsyncStream<HostTransportEvent>.Continuation
    var keepaliveOwner: KeepaliveOwner
    private(set) var sent: [(ClientConnectionID, ServerMessage)] = []
    private(set) var disconnected: [ClientConnectionID] = []

    init(keepaliveOwner: KeepaliveOwner) {
        self.keepaliveOwner = keepaliveOwner
        var made: AsyncStream<HostTransportEvent>.Continuation!
        events = AsyncStream { made = $0 }
        continuation = made
    }
    func start(roomCode: String) async throws {}
    func stop() { continuation.finish() }
    func send(_ message: ServerMessage, to connection: ClientConnectionID) async { sent.append((connection, message)) }
    func broadcast(_ message: ServerMessage) async {}
    func disconnect(_ connection: ClientConnectionID) { disconnected.append(connection) }
    func deliver(_ event: HostTransportEvent) { continuation.yield(event) }

    var pingCount: Int { sent.filter { if case .ping = $0.1 { return true }; return false }.count }
    var welcomeCount: Int { sent.filter { if case .welcome = $0.1 { return true }; return false }.count }
}

/// A client transport that welcomes the join, then stays silent.
@MainActor
final class FakeClientTransport: ClientTransport {
    let events: AsyncStream<ClientTransportEvent>
    private let continuation: AsyncStream<ClientTransportEvent>.Continuation
    var keepaliveOwner: KeepaliveOwner
    private(set) var disconnectCalls = 0
    let seat = UUID()

    init(keepaliveOwner: KeepaliveOwner) {
        self.keepaliveOwner = keepaliveOwner
        var made: AsyncStream<ClientTransportEvent>.Continuation!
        events = AsyncStream { made = $0 }
        continuation = made
    }
    func connect() async throws { continuation.yield(.connected) }
    func send(_ message: ClientMessage) async throws {
        if case .join = message {
            let me = PlayerState(id: seat, name: "Fake")
            let snapshot = GameSnapshot(roomCode: "FAKE", phase: .board, viewerID: seat, categories: [], activeClue: nil,
                                        revealedAnswer: nil, players: [me], buzzerStateByPlayer: [seat: .disabled],
                                        lockedInPlayerIDs: [])
            continuation.yield(.received(.welcome(playerID: seat, snapshot: snapshot)))
        }
    }
    func disconnect() { disconnectCalls += 1; continuation.finish() }
}

private func snapshots(in inbox: [ServerMessage]) -> [GameSnapshot] { inbox.compactMap(snapshotMessage) }

@MainActor
func runTransportChecks() async {
    // MARK: Part 1: thumbnails and the welcome

    let container = try! ModelContainer(for: Clue.self, Category.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(container)
    let category = Category(title: "Pics", displayOrder: 0)
    context.insert(category)
    let imgA = Clue(category: category, question: "A?", answer: "a", points: 200, imageData: pngData(red: 0.9, green: 0.2, blue: 0.1))
    let imgB = Clue(category: category, question: "B?", answer: "b", points: 400, imageData: pngData(red: 0.1, green: 0.3, blue: 0.9))
    let plain = Clue(category: category, question: "C?", answer: "c", points: 600)
    for c in [imgA, imgB, plain] { context.insert(c) }
    try! context.save()

    let session = GameSession(snapshotStore: nil)
    session.loadContent(categories: [category], finalJeopardyClue: nil)
    let host = MultiplayerHostCoordinator(session: session, makeTransport: { onFailure in
        let transport = LocalBonjourHostTransport(advertisesBonjour: false)
        transport.onListenerFailed = onFailure
        return transport
    })
    await host.startHosting()
    guard let port = host.listeningPort else { print("no port"); failures += 1; return }

    section("Welcome carries the first snapshot (no duplicate after it)")
    let c1 = TestClient(port: port)
    _ = await c1.connect()
    c1.send(.join(roomCode: host.roomCode, name: "Ann", playerID: nil, pin: host.roomPIN))
    guard case .welcome(let annID, let welcomeSnapshot)? = await c1.next(where: { if case .welcome = $0 { return true }; return false }) else {
        check(false, "welcome"); return
    }
    check(welcomeSnapshot.players.first { $0.id == annID }?.isConnected == true, "the welcome snapshot already shows Ann online")
    try? await Task.sleep(for: .milliseconds(400))
    check(snapshots(in: c1.inbox).isEmpty, "no stateSnapshot follows the welcome when nothing changed")

    section("Thumbnail: once per clue per connection")
    session.selectClue(imgA)
    let first = await c1.next(where: { snapshotMessage($0)?.activeClue?.id == imgA.id })
    let firstClue = first.flatMap(snapshotMessage)?.activeClue
    check(firstClue?.imageThumbnailData != nil && firstClue?.hasImage == true, "the first snapshot of a clue carries the thumbnail")
    let sizeWithImage = firstClue?.imageThumbnailData?.count ?? 0
    session.openBuzzers()
    let second = await c1.next(where: { snapshotMessage($0)?.activeClue?.id == imgA.id })
    check(second.flatMap(snapshotMessage)?.activeClue?.imageThumbnailData == nil && second.flatMap(snapshotMessage)?.activeClue?.hasImage == true,
          "a later snapshot of the same clue omits it, hasImage stays true (saved \(sizeWithImage) B)")
    session.adjustScore(playerID: annID, by: 100)
    let third = await c1.next(where: { snapshotMessage($0)?.players.first { $0.id == annID }?.score == 100 })
    check(third.flatMap(snapshotMessage)?.activeClue?.imageThumbnailData == nil, "...and so does every one after")

    section("Thumbnail: sent again for a new clue, a changed image, a reopened clue")
    session.closeActiveClue()
    _ = await c1.next(where: { snapshotMessage($0)?.activeClue == nil })
    session.selectClue(imgB)
    let b = await c1.next(where: { snapshotMessage($0)?.activeClue?.id == imgB.id })
    check(b.flatMap(snapshotMessage)?.activeClue?.imageThumbnailData != nil, "a different clue gets its own thumbnail")
    session.selectClue(imgA)   // straight from B to A, no close in between
    let a2 = await c1.next(where: { snapshotMessage($0)?.activeClue?.id == imgA.id })
    check(a2.flatMap(snapshotMessage)?.activeClue?.imageThumbnailData != nil, "switching clue directly resends")
    session.closeActiveClue()
    _ = await c1.next(where: { snapshotMessage($0)?.activeClue == nil })
    session.selectClue(imgA)
    let a3 = await c1.next(where: { snapshotMessage($0)?.activeClue?.id == imgA.id })
    check(a3.flatMap(snapshotMessage)?.activeClue?.imageThumbnailData != nil, "reopening the same clue after closing it resends")
    imgA.imageData = pngData(red: 0.2, green: 0.8, blue: 0.2)
    session.refreshActiveClueMedia()   // the Host replaced the image while the clue is open
    let edited = await c1.next(where: { snapshotMessage($0)?.activeClue?.imageThumbnailData != nil })
    check(edited != nil, "an image changed on the open clue is sent again")
    session.selectClue(plain)
    let p = await c1.next(where: { snapshotMessage($0)?.activeClue?.id == plain.id })
    check(p.flatMap(snapshotMessage)?.activeClue?.hasImage == false && p.flatMap(snapshotMessage)?.activeClue?.imageThumbnailData == nil, "a clue without an image: hasImage false, no bytes")
    session.selectClue(imgA)
    let back = await c1.next(where: { snapshotMessage($0)?.activeClue?.id == imgA.id })
    check(back.flatMap(snapshotMessage)?.activeClue?.imageThumbnailData != nil, "image clue after an image-less one gets its thumbnail")

    section("Thumbnail: per connection (a second phone, a reconnect)")
    let c2 = TestClient(port: port)
    _ = await c2.connect()
    c2.send(.join(roomCode: host.roomCode, name: "Ben", playerID: nil, pin: host.roomPIN))
    if case .welcome(_, let snap)? = await c2.next(where: { if case .welcome = $0 { return true }; return false }) {
        check(snap.activeClue?.imageThumbnailData != nil, "a phone joining mid-clue gets the thumbnail in its welcome")
    } else { check(false, "second welcome") }
    let seenByAnn = await c1.next(where: { snapshotMessage($0)?.players.count == 2 })
    check(seenByAnn.flatMap(snapshotMessage)?.activeClue?.imageThumbnailData == nil, "Ann, who already has it, is not sent it again")
    try? await Task.sleep(for: .milliseconds(300))
    check(snapshots(in: c2.inbox).allSatisfy { $0.players.count == 2 } || c2.inbox.isEmpty, "Ben got no extra snapshot right after his welcome")
    c1.close()
    try? await Task.sleep(for: .milliseconds(300))
    let c1b = TestClient(port: port)
    _ = await c1b.connect()
    c1b.send(.join(roomCode: host.roomCode, name: "Ann", playerID: annID, pin: host.roomPIN))
    if case .welcome(let id, let snap)? = await c1b.next(where: { if case .welcome = $0 { return true }; return false }) {
        check(id == annID && snap.activeClue?.imageThumbnailData != nil, "a reconnecting phone (new connection) gets the thumbnail again")
    } else { check(false, "reconnect welcome") }
    c1b.close(); c2.close()

    section("Phone store keeps the image while the Host omits it")
    let suite = "jeopardy-transport-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let phone = makeStore(defaults)
    phone.join(target(port, code: host.roomCode, pin: host.roomPIN, name: "Cleo"))
    check(await waitUntil { phone.connectionState == .connected && phone.snapshot?.activeClue?.id == imgA.id }, "phone joined mid-clue")
    let shown = phone.snapshot?.activeClue?.imageThumbnailData
    check(shown != nil, "it shows the image (from the welcome)")
    session.openBuzzers()
    check(await waitUntil { phone.myBuzzerState == .open }, "(a repeat snapshot arrived)")
    check(phone.snapshot?.activeClue?.imageThumbnailData == shown, "the cached image is still shown (and can still be zoomed)")
    session.adjustScore(playerID: annID, by: 50)
    check(await waitUntil { phone.snapshot?.players.first { $0.id == annID }?.score == 150 } && phone.snapshot?.activeClue?.imageThumbnailData == shown,
          "...across further snapshots")
    session.selectClue(imgB)
    check(await waitUntil { phone.snapshot?.activeClue?.id == imgB.id && phone.snapshot?.activeClue?.imageThumbnailData != nil && phone.snapshot?.activeClue?.imageThumbnailData != shown },
          "a new clue replaces it with the new image")
    session.selectClue(plain)
    check(await waitUntil { phone.snapshot?.activeClue?.id == plain.id && phone.snapshot?.activeClue?.imageThumbnailData == nil }, "a clue with no image shows none (stale image dropped)")
    session.closeActiveClue()
    check(await waitUntil { phone.snapshot?.activeClue == nil }, "no clue, no image")
    phone.leave()
    host.stopHosting()
    defaults.removePersistentDomain(forName: suite)

    // MARK: Part 2: keepalive ownership

    section("Host: keepalive owned by the app (the LAN default)")
    check(LocalBonjourHostTransport(advertisesBonjour: false).keepaliveOwner == .application, "the LAN host transport leaves keepalive to the app")
    check(LocalBonjourClientTransport(endpoint: .url(URL(string: "ws://127.0.0.1:1")!)).keepaliveOwner == .application, "the LAN client transport too")
    for owner in [KeepaliveOwner.application, .transport] {
        let fake = FakeHostTransport(keepaliveOwner: owner)
        let s = GameSession(snapshotStore: nil)
        let coordinator = MultiplayerHostCoordinator(session: s, makeTransport: { _ in fake },
                                                     heartbeatInterval: .milliseconds(120), silenceLimit: .milliseconds(450))
        await coordinator.startHosting()
        let connection = ClientConnectionID()
        fake.deliver(.clientConnected(connection))
        fake.deliver(.received(connection, .join(roomCode: coordinator.roomCode, name: "Zed", playerID: nil, pin: coordinator.roomPIN)))
        check(await waitUntil { fake.welcomeCount == 1 }, "\(owner): the phone is welcomed")
        try? await Task.sleep(for: .milliseconds(900))
        if owner == .application {
            check(fake.pingCount >= 3, "app-owned: the coordinator pings (\(fake.pingCount) pings)")
            check(fake.disconnected.contains(connection), "app-owned: a silent connection is dropped after the silence limit")
        } else {
            check(fake.pingCount == 0, "transport-owned: no app-level ping frame is ever sent")
            check(fake.disconnected.isEmpty && coordinator.isPlayerConnected(s.players.first!.id), "transport-owned: no silence timeout, the player stays connected")
        }
        check(fake.sent.filter { if case .stateSnapshot = $0.1 { return true }; return false }.isEmpty, "\(owner): no snapshot follows the welcome")
        coordinator.stopHosting()
    }

    section("Phone: keepalive owned by the app vs. the transport")
    for owner in [KeepaliveOwner.application, .transport] {
        let d = UserDefaults(suiteName: suite + "-\(owner)")!
        var made: [FakeClientTransport] = []
        let store = PlayerSessionStore(defaults: d, makeTransport: { _ in
            let t = FakeClientTransport(keepaliveOwner: owner); made.append(t); return t
        })
        store.silenceLimit = .milliseconds(300)
        store.watchdogTick = .milliseconds(100)
        store.join(.init(endpoint: .url(URL(string: "ws://fake.invalid")!), hostName: "Fake", roomCode: "FAKE", pin: "0000", name: "Fake"))
        check(await waitUntil { store.connectionState == .connected }, "\(owner): joined")
        try? await Task.sleep(for: .milliseconds(900))
        if owner == .application {
            check((made.first?.disconnectCalls ?? 0) >= 1 && made.count >= 2, "app-owned: the watchdog drops a silent Host and reconnects (\(made.count) transports)")
        } else {
            check(made.count == 1 && made[0].disconnectCalls == 0 && store.connectionState == .connected, "transport-owned: no watchdog, the link is left to the transport")
        }
        store.leave()
        d.removePersistentDomain(forName: suite + "-\(owner)")
    }

    section("Practice mode is not dropped when idle")
    let pd = UserDefaults(suiteName: suite + "-practice")!
    let solo = PlayerSessionStore(defaults: pd)
    solo.silenceLimit = .milliseconds(300)
    solo.watchdogTick = .milliseconds(100)
    solo.startPractice()
    check(await waitUntil { solo.connectionState == .connected && solo.snapshot != nil }, "practice connected")
    try? await Task.sleep(for: .milliseconds(900))
    check(solo.connectionState == .connected && solo.snapshot != nil && solo.practice?.keepaliveOwner == .transport, "still connected after sitting idle for 3x the silence limit")
    solo.leave()
    pd.removePersistentDomain(forName: suite + "-practice")
}
