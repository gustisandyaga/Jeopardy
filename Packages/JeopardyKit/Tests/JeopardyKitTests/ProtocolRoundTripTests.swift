//
//  ProtocolRoundTripTests.swift
//  JeopardyKitTests
//
//  Every message survives encode -> decode unchanged, the JSON has the shape
//  the protocol promises, and the "never send the answer" rule is enforced on
//  the bytes, not just on the type.
//

import Foundation
import Testing
@testable import JeopardyKit

// MARK: - Fixtures

private let clueID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let ann = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
private let ben = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!

private func sampleSnapshot() -> GameSnapshot {
    var annState = PlayerState(id: ann, name: "Ann", score: 400)
    annState.finalWager = 200
    return GameSnapshot(
        roomCode: "ABCD",
        phase: .clueActive,
        viewerID: ann,
        categories: [
            CategoryDTO(id: UUID(), title: "History", rulesText: "Dates matter", clues: [
                ClueTileDTO(id: clueID, pointValue: 200, isOpened: false, isDailyDouble: false),
                ClueTileDTO(id: UUID(), pointValue: 400, isOpened: true, isDailyDouble: true),
            ]),
        ],
        activeClue: CluePromptDTO(
            id: clueID, categoryTitle: "History", pointValue: 200,
            question: "Who was first?", interactionMode: .multipleChoice,
            choices: ["A", "B", "C", "D"], eliminatedChoiceIndices: [1, 3],
            hasVideo: true, hasAudio: false, imageThumbnailData: Data([0xFF, 0xD8, 0xFF])),
        revealedAnswer: RevealedAnswerDTO(
            clueID: clueID, answer: "Ada", correctChoiceIndex: 2, choiceIndexByPlayer: [ann: 2, ben: 0]),
        players: [annState, PlayerState(id: ben, name: "Ben")],
        buzzerStateByPlayer: [
            ann: .active, ben: .queued(position: 1), UUID(): .open, UUID(): .disabled, UUID(): .lockedOut,
        ],
        lockedInPlayerIDs: [ann, ben],
        mySubmittedChoiceIndex: 2,
        boardControllerPlayerID: ben,
        dailyDoublePlayerID: ann,
        dailyDoubleWager: 500)
}

private func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

private func jsonObject<T: Encodable>(_ value: T) throws -> [String: Any] {
    let data = try JSONEncoder().encode(value)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

// MARK: - Messages

@Suite("Protocol round trips")
struct ProtocolRoundTripTests {

    static let clientMessages: [ClientMessage] = [
        .join(roomCode: "ABCD", name: "Ann", playerID: nil),
        .join(roomCode: "ABCD", name: "Ann", playerID: ann),
        .join(roomCode: "ABCD", name: "Ann", playerID: nil, pin: "0427"),
        .buzz(clueID: clueID),
        .submitChoice(clueID: clueID, choiceIndex: 2),
        .submitWager(amount: 1500),
        .submitFinalAnswer(selectedChoiceIndex: 1, textAnswer: nil),
        .submitFinalAnswer(selectedChoiceIndex: nil, textAnswer: "Ada Lovelace"),
        .useGimmick(.fiftyFifty, clueID: clueID),
        .useGimmick(.phoneAFriend, clueID: nil),
        .pong(nonce: 9_007_199_254_740_993),
    ]

    static let serverMessages: [ServerMessage] = [
        .welcome(playerID: ann, snapshot: sampleSnapshot()),
        .rejected(reason: .buzzersClosed, message: "Wait for the Host."),
        .rejected(reason: .invalidPIN, message: "Wrong PIN."),
        .stateSnapshot(sampleSnapshot()),
        .buzzersOpened(clueID: clueID),
        .buzzLocked(clueID: clueID, playerID: ben),
        .ping(nonce: 42),
        .gameEnded(finalPlayers: [PlayerState(id: ann, name: "Ann", score: 1200)]),
    ]

    @Test("Every ClientMessage round-trips", arguments: clientMessages)
    func clientRoundTrip(message: ClientMessage) throws {
        #expect(try roundTrip(message) == message)
    }

    @Test("join carries the PIN as a plain field, omitted when nil, and an old join still decodes")
    func joinPIN() throws {
        let withPIN = try jsonObject(ClientMessage.join(roomCode: "ABCD", name: "Ann", playerID: nil, pin: "0427"))
        #expect(withPIN["pin"] as? String == "0427")
        let without = try jsonObject(ClientMessage.join(roomCode: "ABCD", name: "Ann", playerID: nil))
        #expect(without["pin"] == nil)
        let old = Data(#"{"type":"join","roomCode":"ABCD","name":"Ann"}"#.utf8)
        #expect(try JSONDecoder().decode(ClientMessage.self, from: old)
                == .join(roomCode: "ABCD", name: "Ann", playerID: nil, pin: nil))
    }

    @Test("Every ServerMessage round-trips", arguments: serverMessages)
    func serverRoundTrip(message: ServerMessage) throws {
        #expect(try roundTrip(message) == message)
    }

    @Test("Messages round-trip inside a versioned envelope")
    func envelopeRoundTrip() throws {
        for message in Self.clientMessages {
            let data = try WireCodec.encode(message, sentAtMs: 1_700_000_000_000)
            let decoded = try WireCodec.decode(ClientMessage.self, from: data)
            #expect(decoded.payload == message)
            #expect(decoded.protocolVersion == 1)
            #expect(decoded.sentAtMs == 1_700_000_000_000)
        }
        for message in Self.serverMessages {
            let data = try WireCodec.encode(message)
            #expect(try WireCodec.decode(ServerMessage.self, from: data).payload == message)
        }
    }

    @Test("A newer protocol version is refused before the payload is read")
    func newerVersionRefused() throws {
        let data = Data(#"{"protocolVersion":99,"sentAtMs":0,"payload":{"type":"somethingNew"}}"#.utf8)
        #expect(throws: WireCodecError.unsupportedVersion(99)) {
            try WireCodec.decode(ClientMessage.self, from: data)
        }
    }

    @Test("Each message carries an explicit string `type` discriminator")
    func discriminators() throws {
        let client = try Self.clientMessages.map { try #require(try jsonObject($0)["type"] as? String) }
        #expect(Set(client) == ["join", "buzz", "submitChoice", "submitWager", "submitFinalAnswer", "useGimmick", "pong"])
        let server = try Self.serverMessages.map { try #require(try jsonObject($0)["type"] as? String) }
        #expect(Set(server) == ["welcome", "rejected", "stateSnapshot", "buzzersOpened", "buzzLocked", "ping", "gameEnded"])
    }

    @Test("An unknown message type fails to decode instead of becoming something else")
    func unknownTypeThrows() {
        let data = Data(#"{"type":"teleport"}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ClientMessage.self, from: data) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ServerMessage.self, from: data) }
    }

    // MARK: Buzzer states

    @Test("All five buzzer states round-trip with a stable shape", arguments: [
        PlayerBuzzerState.disabled, .open, .active, .queued(position: 3), .lockedOut,
    ])
    func buzzerStates(state: PlayerBuzzerState) throws {
        #expect(try roundTrip(state) == state)
    }

    @Test("queued carries its position as a plain field")
    func queuedShape() throws {
        let object = try jsonObject(PlayerBuzzerState.queued(position: 2))
        #expect(object["state"] as? String == "queued")
        #expect(object["position"] as? Int == 2)
    }

    // MARK: Snapshot shape

    @Test("UUID-keyed dictionaries are JSON objects, not alternating arrays")
    func uuidKeyedDictionariesAreObjects() throws {
        let object = try jsonObject(sampleSnapshot())
        let buzzers = try #require(object["buzzerStateByPlayer"] as? [String: Any])
        #expect(buzzers[ann.uuidString] != nil)
        let revealed = try #require(object["revealedAnswer"] as? [String: Any])
        let picks = try #require(revealed["choiceIndexByPlayer"] as? [String: Int])
        #expect(picks[ben.uuidString] == 0)
    }

    @Test("Identical snapshots encode to identical bytes")
    func snapshotEncodingIsDeterministic() throws {
        let snapshot = sampleSnapshot()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(try encoder.encode(snapshot) == encoder.encode(snapshot))
    }

    // MARK: Secrecy

    @Test("CluePromptDTO never serializes an answer or the correct choice")
    func promptHasNoAnswer() throws {
        let prompt = CluePromptDTO(
            id: clueID, categoryTitle: "History", pointValue: 200, question: "Who was first?",
            interactionMode: .multipleChoice, choices: ["Ada", "Grace"], eliminatedChoiceIndices: [1])
        let object = try jsonObject(prompt)
        #expect(Set(object.keys) == [
            "id", "categoryTitle", "pointValue", "question", "interactionMode",
            "choices", "eliminatedChoiceIndices", "hasVideo", "hasAudio", "isDailyDouble", "hasImage",
        ])
        #expect(!object.keys.contains { $0.lowercased().contains("answer") })
        #expect(!object.keys.contains("correctChoiceIndex"))
    }

    @Test("A snapshot with no reveal contains no answer text anywhere")
    func unrevealedSnapshotHasNoAnswerKeys() throws {
        var snapshot = sampleSnapshot()
        snapshot.revealedAnswer = nil
        let text = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
        #expect(!text.contains("\"answer\""))
        #expect(!text.contains("correctChoiceIndex"))
        #expect(!text.contains("revealedAnswer"))
    }

    @Test("Tiles carry no question or answer text")
    func tileHasNoText() throws {
        let object = try jsonObject(ClueTileDTO(id: clueID, pointValue: 200, isOpened: false, isDailyDouble: false))
        #expect(Set(object.keys) == ["id", "pointValue", "isOpened", "isDailyDouble"])
    }

    // MARK: PlayerState

    @Test("PlayerState written before finalSelectedChoiceIndex existed still decodes")
    func legacyPlayerStateDecodes() throws {
        let json = """
        {"id":"AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA","name":"Ann","score":300,"isConnected":true,
         "usedPhoneAFriend":false,"usedFiftyFifty":true,"finalWager":100}
        """
        let player = try JSONDecoder().decode(PlayerState.self, from: Data(json.utf8))
        #expect(player.score == 300)
        #expect(player.usedFiftyFifty)
        #expect(player.finalWager == 100)
        #expect(player.finalSelectedChoiceIndex == nil)
    }

    @Test("Board control and the Daily Double assignment round-trip as plain fields")
    func boardControlAndDailyDouble() throws {
        let snapshot = sampleSnapshot()
        #expect(try roundTrip(snapshot) == snapshot)
        let object = try jsonObject(snapshot)
        #expect(object["boardControllerPlayerID"] as? String == ben.uuidString)
        #expect(object["dailyDoublePlayerID"] as? String == ann.uuidString)
        #expect(object["dailyDoubleWager"] as? Int == 500)
    }

    @Test("The new snapshot fields are omitted when nil, and a snapshot without them still decodes")
    func newSnapshotFieldsAreAdditive() throws {
        var snapshot = sampleSnapshot()
        snapshot.boardControllerPlayerID = nil
        snapshot.dailyDoublePlayerID = nil
        snapshot.dailyDoubleWager = nil
        let object = try jsonObject(snapshot)
        #expect(object["boardControllerPlayerID"] == nil)
        #expect(object["dailyDoublePlayerID"] == nil)
        #expect(object["dailyDoubleWager"] == nil)
        // Bytes from before the fields existed are exactly this.
        let decoded = try JSONDecoder().decode(GameSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded.boardControllerPlayerID == nil && decoded.dailyDoubleWager == nil)
        #expect(decoded == snapshot)
    }

    @Test("A clue prompt carries isDailyDouble, and one from an older Host (no key) reads as false")
    func promptDailyDoubleFlag() throws {
        var prompt = CluePromptDTO(id: ann, categoryTitle: "History", pointValue: 400, question: "Q?", interactionMode: .buzzer, isDailyDouble: true)
        #expect(try roundTrip(prompt) == prompt)
        #expect(try jsonObject(prompt)["isDailyDouble"] as? Bool == true)
        prompt.isDailyDouble = false
        var object = try jsonObject(prompt)
        object.removeValue(forKey: "isDailyDouble")
        let old = try JSONDecoder().decode(CluePromptDTO.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.isDailyDouble == false && old == prompt)
    }

    @Test("hasImage: round trips, defaults from the bytes for an older Host, and survives omitted bytes")
    func promptHasImageFlag() throws {
        // The Host strips the bytes from repeat snapshots but keeps hasImage true.
        var stripped = CluePromptDTO(id: ann, categoryTitle: "C", pointValue: 200, question: "Q", interactionMode: .buzzer,
                                     imageThumbnailData: nil, hasImage: true)
        #expect(stripped.hasImage && stripped.imageThumbnailData == nil)
        #expect(try roundTrip(stripped) == stripped)
        #expect(try jsonObject(stripped)["hasImage"] as? Bool == true)
        #expect(try jsonObject(stripped)["imageThumbnailData"] == nil)

        // Not given: inferred from the bytes, so existing call sites keep meaning what they meant.
        let withBytes = CluePromptDTO(id: ann, categoryTitle: "C", pointValue: 200, question: "Q", interactionMode: .buzzer,
                                      imageThumbnailData: Data([1, 2, 3]))
        #expect(withBytes.hasImage)
        #expect(!CluePromptDTO(id: ann, categoryTitle: "C", pointValue: 200, question: "Q", interactionMode: .buzzer).hasImage)

        // An older Host never wrote the key: bytes present -> true, absent -> false.
        for (prompt, expected) in [(withBytes, true), (stripped, false)] {
            var object = try jsonObject(prompt)
            object.removeValue(forKey: "hasImage")
            let old = try JSONDecoder().decode(CluePromptDTO.self, from: JSONSerialization.data(withJSONObject: object))
            #expect(old.hasImage == expected)
        }
        stripped.hasImage = false
        #expect(try roundTrip(stripped).hasImage == false)
    }

    @Test("Two players may submit the identical Final Jeopardy answer")
    func identicalFinalAnswers() throws {
        var a = PlayerState(id: ann, name: "Ann")
        var b = PlayerState(id: ben, name: "Ben")
        a.finalTextAnswer = "Ada Lovelace"
        b.finalTextAnswer = "Ada Lovelace"
        #expect(try roundTrip([a, b]) == [a, b])
    }
}


// MARK: - Keepalive ownership

@MainActor
private final class BareHostTransport: HostTransport {
    let events = AsyncStream<HostTransportEvent> { _ in }
    func start(roomCode: String) async throws {}
    func stop() {}
    func send(_ message: ServerMessage, to connection: ClientConnectionID) async {}
    func broadcast(_ message: ServerMessage) async {}
    func disconnect(_ connection: ClientConnectionID) {}
}

@MainActor
private final class BareClientTransport: ClientTransport {
    let events = AsyncStream<ClientTransportEvent> { _ in }
    func connect() async throws {}
    func send(_ message: ClientMessage) async throws {}
    func disconnect() {}
}

@MainActor
private final class RelayLikeTransport: ClientTransport {
    let events = AsyncStream<ClientTransportEvent> { _ in }
    var keepaliveOwner: KeepaliveOwner { .transport }
    func connect() async throws {}
    func send(_ message: ClientMessage) async throws {}
    func disconnect() {}
}

@Suite("Keepalive ownership")
@MainActor
struct KeepaliveOwnerTests {
    @Test("A transport that says nothing leaves keepalive to the app; one can take it over")
    func defaults() {
        #expect(BareHostTransport().keepaliveOwner == .application)
        #expect(BareClientTransport().keepaliveOwner == .application)
        #expect(RelayLikeTransport().keepaliveOwner == .transport)
        // Through the protocol existential, as the coordinator and the store see it.
        let any: any ClientTransport = RelayLikeTransport()
        #expect(any.keepaliveOwner == .transport)
    }
}
