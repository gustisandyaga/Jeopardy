//
//  BoardStorage.swift
//  Jeopardy
//
//  Exports/imports the entire board (categories, clues, media, Final
//  Jeopardy clue) to a single self-contained JSON file so the Host can back
//  up a board or reuse it later. Media (image/audio/video bytes) is embedded
//  as base64 so the .json file is fully portable on its own.
//
//  File format
//   - formatVersion 4 (current): categories[] each holding their clues[], plus
//     an optional finalJeopardyClue. Content only.
//   - formatVersion 1–3 (legacy): a flat clues[] keyed by a category-name
//     string, plus categories[] of name/rules. Still importable — it is
//     converted to the version-4 shape on the way in. Those files also carried
//     opened/crossed-out/50:50 state; that is match state now (GameSession),
//     so it is read and discarded, and an old mid-game board imports unplayed.
//
//  NOTE: Player rosters/scores and ALL playthrough state are intentionally
//  NOT included — this saves the *board* (questions), not a game session.
//

import Foundation
import SwiftData
internal import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#endif

// MARK: - Current format (version 4)

struct ClueExport: Codable {
    var question: String
    var answer: String
    var points: Int
    var isDailyDouble: Bool
    var isMultiplePeople: Bool
    var isMultipleChoice: Bool
    var choiceOptions: [String]
    var correctChoiceIndex: Int
    var imageDataBase64: String?
    var audioDataBase64: String?
    var videoDataBase64: String?
    var videoFileExtension: String?
    var answerImageDataBase64: String?
}

struct CategoryExport: Codable {
    var title: String
    var rulesText: String
    var displayOrder: Int
    var clues: [ClueExport]
}

struct BoardExport: Codable {
    static let currentFormatVersion = 4

    var formatVersion: Int
    var savedAt: Date
    var categories: [CategoryExport]
    var finalJeopardyClue: ClueExport?
}

// MARK: - Legacy format (versions 1–3)

private struct LegacyClueExport: Decodable {
    var category: String
    var question: String
    var answer: String
    var points: Int
    var isFinalJeopardy: Bool
    var isDailyDouble: Bool
    var isMultiplePeople: Bool
    var isMultipleChoice: Bool
    var choiceOptions: [String]
    var correctChoiceIndex: Int
    var imageDataBase64: String?
    var audioDataBase64: String?
    var videoDataBase64: String?
    var videoFileExtension: String?
    var answerImageDataBase64: String?

    // Old playthrough keys (isOpened, eliminatedChoiceIndices, fiftyFiftyUsed)
    // are deliberately not listed: JSONDecoder ignores unknown keys.
    private enum CodingKeys: String, CodingKey {
        case category, question, answer, points, isFinalJeopardy
        case isDailyDouble, isMultiplePeople
        case isMultipleChoice, choiceOptions, correctChoiceIndex
        case imageDataBase64, audioDataBase64
        case videoDataBase64, videoFileExtension, answerImageDataBase64
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        category = try values.decode(String.self, forKey: .category)
        question = try values.decode(String.self, forKey: .question)
        answer = try values.decode(String.self, forKey: .answer)
        points = try values.decode(Int.self, forKey: .points)
        isFinalJeopardy = try values.decodeIfPresent(Bool.self, forKey: .isFinalJeopardy) ?? false
        isDailyDouble = try values.decodeIfPresent(Bool.self, forKey: .isDailyDouble) ?? false
        isMultiplePeople = try values.decodeIfPresent(Bool.self, forKey: .isMultiplePeople) ?? false
        isMultipleChoice = try values.decodeIfPresent(Bool.self, forKey: .isMultipleChoice) ?? false
        choiceOptions = try values.decodeIfPresent([String].self, forKey: .choiceOptions) ?? []
        correctChoiceIndex = try values.decodeIfPresent(Int.self, forKey: .correctChoiceIndex) ?? 0
        imageDataBase64 = try values.decodeIfPresent(String.self, forKey: .imageDataBase64)
        audioDataBase64 = try values.decodeIfPresent(String.self, forKey: .audioDataBase64)
        videoDataBase64 = try values.decodeIfPresent(String.self, forKey: .videoDataBase64)
        videoFileExtension = try values.decodeIfPresent(String.self, forKey: .videoFileExtension)
        answerImageDataBase64 = try values.decodeIfPresent(String.self, forKey: .answerImageDataBase64)
    }

    var asClueExport: ClueExport {
        ClueExport(
            question: question, answer: answer, points: points,
            isDailyDouble: isDailyDouble, isMultiplePeople: isMultiplePeople,
            isMultipleChoice: isMultipleChoice, choiceOptions: choiceOptions,
            correctChoiceIndex: correctChoiceIndex,
            imageDataBase64: imageDataBase64, audioDataBase64: audioDataBase64,
            videoDataBase64: videoDataBase64, videoFileExtension: videoFileExtension,
            answerImageDataBase64: answerImageDataBase64
        )
    }
}

private struct LegacyCategoryInfoExport: Decodable {
    var name: String
    var rulesText: String?
}

private struct LegacyBoardExport: Decodable {
    var categories: [LegacyCategoryInfoExport]
    var clues: [LegacyClueExport]

    private enum CodingKeys: String, CodingKey { case categories, clues }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // The earliest files had no rules table at all.
        categories = try values.decodeIfPresent([LegacyCategoryInfoExport].self, forKey: .categories) ?? []
        clues = try values.decode([LegacyClueExport].self, forKey: .clues)
    }

    /// The old board sorted its columns alphabetically by name, so that is the
    /// order a legacy file is given — an imported board looks the way it did.
    func converted(savedAt: Date) -> BoardExport {
        let rules = Dictionary(
            categories.map { ($0.name, $0.rulesText ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        let regular = clues.filter { !$0.isFinalJeopardy }
        let names = Set(regular.map(\.category)).sorted()

        let categoryExports = names.enumerated().map { index, name in
            CategoryExport(
                title: name,
                rulesText: rules[name] ?? "",
                displayOrder: index,
                clues: regular.filter { $0.category == name }.map(\.asClueExport)
            )
        }
        return BoardExport(
            formatVersion: BoardExport.currentFormatVersion,
            savedAt: savedAt,
            categories: categoryExports,
            finalJeopardyClue: clues.first(where: \.isFinalJeopardy)?.asClueExport
        )
    }
}

private struct FormatProbe: Decodable {
    var formatVersion: Int?
    var savedAt: Date?
}

enum BoardImportError: LocalizedError {
    case newerThanThisApp(Int)

    var errorDescription: String? {
        switch self {
        case .newerThanThisApp(let version):
            return "This board file is format version \(version), which is newer than this version of Jeopardy understands."
        }
    }
}

enum BoardStorage {

    // MARK: - Decoding (current and legacy)

    static func decodeBoard(from data: Data) throws -> BoardExport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let probe = try decoder.decode(FormatProbe.self, from: data)
        let version = probe.formatVersion ?? 1
        if version > BoardExport.currentFormatVersion {
            throw BoardImportError.newerThanThisApp(version)
        }
        if version == BoardExport.currentFormatVersion {
            return try decoder.decode(BoardExport.self, from: data)
        }
        let legacy = try decoder.decode(LegacyBoardExport.self, from: data)
        return legacy.converted(savedAt: probe.savedAt ?? Date())
    }

    // MARK: - Building/applying an export (platform-independent, testable)

    static func makeExport(context: ModelContext) -> BoardExport? {
        do {
            let categories = try context.fetch(FetchDescriptor<Category>(
                sortBy: [SortDescriptor(\.displayOrder), SortDescriptor(\.title)]))
            let finalClue = try context.fetch(FetchDescriptor<Clue>(
                predicate: #Predicate<Clue> { $0.isFinalJeopardy == true })).first

            let categoryExports = categories.map { category in
                CategoryExport(
                    title: category.title,
                    rulesText: category.rulesText,
                    displayOrder: category.displayOrder,
                    clues: category.clues.sorted { $0.points < $1.points }.map { clueExport(for: $0) }
                )
            }

            return BoardExport(
                formatVersion: BoardExport.currentFormatVersion,
                savedAt: Date(),
                categories: categoryExports,
                finalJeopardyClue: finalClue.map { clueExport(for: $0) }
            )
        } catch {
            print("BoardStorage: failed to read board — \(error.localizedDescription)")
            return nil
        }
    }

    private static func clueExport(for clue: Clue) -> ClueExport {
        var videoBase64: String?
        var videoExt: String?
        if let filename = clue.videoFileName {
            let url = MediaStore.url(for: filename)
            if let data = try? Data(contentsOf: url) {
                videoBase64 = data.base64EncodedString()
                videoExt = (filename as NSString).pathExtension
            }
        }
        return ClueExport(
            question: clue.question,
            answer: clue.answer,
            points: clue.points,
            isDailyDouble: clue.isDailyDouble,
            isMultiplePeople: clue.isMultiplePeople,
            isMultipleChoice: clue.isMultipleChoice,
            choiceOptions: clue.choiceOptions,
            correctChoiceIndex: clue.correctChoiceIndex,
            imageDataBase64: clue.imageData?.base64EncodedString(),
            audioDataBase64: clue.audioData?.base64EncodedString(),
            videoDataBase64: videoBase64,
            videoFileExtension: videoExt,
            answerImageDataBase64: clue.answerImageData?.base64EncodedString()
        )
    }

    static func encodedData(from export: BoardExport) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(export)
    }

    /// Replaces the ENTIRE current board (categories + clues) with the
    /// contents of `export`. Destructive — callers should confirm with the
    /// Host first. Returns false (leaving the board as it was, as far as the
    /// context allows) if it couldn't be applied.
    @discardableResult
    static func applyImport(_ export: BoardExport, to context: ModelContext) -> Bool {
        do {
            try deleteWholeBoard(in: context)

            for (index, categoryExport) in export.categories.sorted(by: { $0.displayOrder < $1.displayOrder }).enumerated() {
                let category = Category(
                    title: categoryExport.title,
                    rulesText: categoryExport.rulesText,
                    displayOrder: index
                )
                context.insert(category)
                for clueExport in categoryExport.clues {
                    context.insert(makeClue(from: clueExport, category: category, isFinalJeopardy: false))
                }
            }

            if let finalExport = export.finalJeopardyClue {
                context.insert(makeClue(from: finalExport, category: nil, isFinalJeopardy: true))
            }

            try context.save()
            return true
        } catch {
            print("BoardStorage: failed to apply import — \(error.localizedDescription)")
            return false
        }
    }

    /// Removes every clue (and its managed video file) and every category.
    ///
    /// Deliberately NOT `context.delete(model:)`: a batch delete of clues is
    /// refused while they still reference a category ("mandatory OTO nullify
    /// inverse on Clue/category"), so it would fail on any non-empty board.
    /// Deleting the objects one by one goes through the normal relationship
    /// rules. Shared by import, Clear Board and Reset Board.
    static func deleteWholeBoard(in context: ModelContext) throws {
        let clues = try context.fetch(FetchDescriptor<Clue>())
        for clue in clues {
            MediaStore.deleteVideo(filename: clue.videoFileName)
            context.delete(clue)
        }
        let categories = try context.fetch(FetchDescriptor<Category>())
        for category in categories {
            context.delete(category)
        }
        try context.save()
    }

    private static func makeClue(from export: ClueExport, category: Category?, isFinalJeopardy: Bool) -> Clue {
        var videoFileName: String?
        if let base64 = export.videoDataBase64, let data = Data(base64Encoded: base64) {
            videoFileName = MediaStore.writeVideoData(data, fileExtension: export.videoFileExtension ?? "mov")
        }
        return Clue(
            category: category,
            question: export.question,
            answer: export.answer,
            points: isFinalJeopardy ? 0 : export.points,
            imageData: export.imageDataBase64.flatMap { Data(base64Encoded: $0) },
            videoFileName: videoFileName,
            audioData: export.audioDataBase64.flatMap { Data(base64Encoded: $0) },
            answerImageData: export.answerImageDataBase64.flatMap { Data(base64Encoded: $0) },
            isFinalJeopardy: isFinalJeopardy,
            isDailyDouble: export.isDailyDouble,
            isMultiplePeople: export.isMultiplePeople,
            isMultipleChoice: export.isMultipleChoice,
            choiceOptions: export.choiceOptions,
            correctChoiceIndex: export.correctChoiceIndex
        )
    }

    // MARK: - macOS file panels

    #if os(macOS)
    static func exportBoard(context: ModelContext) {
        guard let export = makeExport(context: context), let data = encodedData(from: export) else { return }

        let panel = NSSavePanel()
        panel.title = "Save Jeopardy Board"
        panel.nameFieldStringValue = "JeopardyBoard.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url)
            } catch {
                presentAlert(title: "Couldn't Save Board", message: error.localizedDescription)
            }
        }
    }

    /// `onImported` runs only after the board was actually replaced, so the
    /// caller can reset match state that pointed at the old board's clues.
    static func importBoard(context: ModelContext, onImported: () -> Void = {}) {
        let panel = NSOpenPanel()
        panel.title = "Load Jeopardy Board"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let export = try decodeBoard(from: data)
            if applyImport(export, to: context) {
                onImported()
            } else {
                presentAlert(title: "Couldn't Load Board", message: "The board could not be written. The current board may be incomplete.")
            }
        } catch {
            presentAlert(title: "Couldn't Load Board", message: error.localizedDescription)
        }
    }

    private static func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
    #endif
}
