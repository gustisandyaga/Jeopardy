//
//  SessionSnapshotStore.swift
//  Jeopardy
//
//  Reads and writes the in-progress game as one small JSON file at
//  `~/Library/Application Support/Jeopardy/active_session.json` (inside the
//  app's sandbox container), next to the Videos folder MediaStore uses.
//  GameSession owns when to save; this type only knows how.
//
//  Deliberately NOT included: the active clue and whether its answer is
//  showing (a relaunch lands on the board, not mid-clue), and buzzer state
//  (connections don't survive a relaunch).
//

import Foundation

struct SessionSnapshot: Codable, Equatable {
    var version: Int = 1
    var openedClueIDs: [UUID]
    /// Keyed by `Clue.id.uuidString` so the JSON is a plain object.
    var eliminatedChoicesByClue: [String: [Int]]
    var fiftyFiftyUsedClues: [UUID]
    var players: [PlayerState]

    /// Every clue ID the snapshot refers to.
    var referencedClueIDs: Set<UUID> {
        var ids = Set(openedClueIDs)
        ids.formUnion(eliminatedChoicesByClue.keys.compactMap(UUID.init(uuidString:)))
        ids.formUnion(fiftyFiftyUsedClues)
        return ids
    }

    var isEmpty: Bool {
        openedClueIDs.isEmpty && eliminatedChoicesByClue.isEmpty
            && fiftyFiftyUsedClues.isEmpty && players.isEmpty
    }
}

struct SessionSnapshotStore {
    let url: URL

    init(url: URL = SessionSnapshotStore.defaultURL) {
        self.url = url
    }

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Jeopardy/active_session.json")
    }

    func load() -> SessionSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(SessionSnapshot.self, from: data)
        } catch {
            // A corrupt or newer-format file must never block launch.
            print("SessionSnapshotStore: ignoring unreadable snapshot — \(error.localizedDescription)")
            return nil
        }
    }

    func save(_ snapshot: SessionSnapshot) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(snapshot).write(to: url, options: .atomic)
        } catch {
            print("SessionSnapshotStore: failed to save — \(error.localizedDescription)")
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
