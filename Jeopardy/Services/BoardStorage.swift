//
//  BoardStorage.swift
//  Jeopardy
//
//  Exports/imports the entire board (categories, clues, media, Final
//  Jeopardy clue) so the Host can back up a board or reuse it later.
//
//  Two containers, one JSON schema (format version 4):
//   - .zip (the default, "portable bundle"): `board.json` + a `Videos/` folder holding only the
//     videos some clue references. Videos stay real files, so a board with a few videos isn't a
//     multi-hundred-MB base64 string. Built and read with /usr/bin/ditto (no dependencies; a
//     sandboxed app may run it, checked with an ad-hoc sandboxed binary).
//   - .json: everything inline (image/audio/video as base64). Still saved and loaded, and the
//     only form older versions of the app read.
//  Loading sniffs the file's first bytes ("PK") rather than trusting the extension.
//  In board.json a bundled video is `videoFile: "Videos/<name>"` (an optional key, absent in
//  older files), an inline one is `videoDataBase64`.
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
    /// Relative path of the video inside a .zip bundle ("Videos/<name>"). nil in a .json file.
    var videoFile: String?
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

    /// How a clue's video travels in the export.
    enum VideoPacking {
        /// Inline base64 in the JSON (the single-file form).
        case embedded
        /// Copied into this folder (the bundle's `Videos/`) and referenced by `videoFile`.
        case bundled(videosFolder: URL)
    }

    struct ExportResult {
        var export: BoardExport
        /// Clues that name a video file which is no longer on disk (exported without it).
        var missingVideos: Int
    }

    static func makeExport(context: ModelContext, videos: VideoPacking = .embedded) -> ExportResult? {
        var missing = 0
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
                    clues: category.clues.sorted { $0.points < $1.points }.map { clueExport(for: $0, videos: videos, missing: &missing) }
                )
            }

            let export = BoardExport(
                formatVersion: BoardExport.currentFormatVersion,
                savedAt: Date(),
                categories: categoryExports,
                finalJeopardyClue: finalClue.map { clueExport(for: $0, videos: videos, missing: &missing) }
            )
            return ExportResult(export: export, missingVideos: missing)
        } catch {
            print("BoardStorage: failed to read board — \(error.localizedDescription)")
            return nil
        }
    }

    private static func clueExport(for clue: Clue, videos: VideoPacking, missing: inout Int) -> ClueExport {
        var videoBase64: String?
        var videoExt: String?
        var videoFile: String?
        if let filename = clue.videoFileName {
            let url = MediaStore.url(for: filename)
            if FileManager.default.fileExists(atPath: url.path) {
                videoExt = (filename as NSString).pathExtension
                switch videos {
                case .embedded:
                    videoBase64 = (try? Data(contentsOf: url))?.base64EncodedString()
                    if videoBase64 == nil { missing += 1; videoExt = nil }
                case .bundled(let folder):
                    do {
                        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(filename))
                        videoFile = "Videos/" + filename
                    } catch {
                        missing += 1; videoExt = nil
                    }
                }
            } else {
                missing += 1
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
            answerImageDataBase64: clue.answerImageData?.base64EncodedString(),
            videoFile: videoFile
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
    /// `bundleRoot` is the extracted .zip folder (the one holding `Videos/`), nil for a plain .json.
    @discardableResult
    static func applyImport(_ export: BoardExport, to context: ModelContext, bundleRoot: URL? = nil) -> Bool {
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
                    context.insert(makeClue(from: clueExport, category: category, isFinalJeopardy: false, bundleRoot: bundleRoot))
                }
            }

            if let finalExport = export.finalJeopardyClue {
                context.insert(makeClue(from: finalExport, category: nil, isFinalJeopardy: true, bundleRoot: bundleRoot))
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

    private static func makeClue(from export: ClueExport, category: Category?, isFinalJeopardy: Bool, bundleRoot: URL?) -> Clue {
        var videoFileName: String?
        if let relative = export.videoFile, let bundleRoot, let file = bundledVideo(named: relative, in: bundleRoot) {
            videoFileName = try? MediaStore.copyIntoStore(file)
        } else if let base64 = export.videoDataBase64, let data = Data(base64Encoded: base64) {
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

    // MARK: - Orphaned videos

    /// Deletes files in `Application Support/Jeopardy/Videos/` that no clue (including Final
    /// Jeopardy) references: leftovers from a crash, a discarded edit, or an old board. Returns
    /// how many were removed. Files touched in the last hour are spared (see
    /// `MediaStore.pruneOrphanedVideos`). Call it at launch.
    @discardableResult
    static func pruneOrphanedVideos(in context: ModelContext, minimumAge: TimeInterval = 3600) -> Int {
        guard let clues = try? context.fetch(FetchDescriptor<Clue>()) else { return 0 }   // unsure -> delete nothing
        return MediaStore.pruneOrphanedVideos(keeping: Set(clues.compactMap(\.videoFileName)), minimumAge: minimumAge)
    }

    // MARK: - Portable bundle (.zip)

    enum BundleError: LocalizedError {
        case toolFailed(String)
        case notABoard
        case missingBoardJSON

        var errorDescription: String? {
            switch self {
            case .toolFailed(let detail): return "The archive couldn't be processed. \(detail)"
            case .notABoard: return "That file isn't a Jeopardy board."
            case .missingBoardJSON: return "The archive has no board.json, so it isn't a Jeopardy board."
            }
        }
    }

    /// `/usr/bin/ditto` ships with macOS and is allowed inside the app sandbox.
    private static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        do { try process.run() } catch { throw BundleError.toolFailed(error.localizedDescription) }
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw BundleError.toolFailed(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Writes `board.json` + `Videos/` (only referenced videos) as a .zip at `destination`.
    /// - Returns: how many referenced videos were missing on disk (exported without them).
    @discardableResult
    static func writeBundle(context: ModelContext, to destination: URL) throws -> Int {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("jeopardy-bundle-\(UUID().uuidString)", isDirectory: true)
        let videos = staging.appendingPathComponent("Videos", isDirectory: true)
        try fm.createDirectory(at: videos, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        guard let result = makeExport(context: context, videos: .bundled(videosFolder: videos)),
              let json = encodedData(from: result.export) else { throw BundleError.notABoard }
        try json.write(to: staging.appendingPathComponent("board.json"))
        // No board videos: leave the empty folder out so the archive is just board.json.
        if (try? fm.contentsOfDirectory(atPath: videos.path))?.isEmpty ?? true { try? fm.removeItem(at: videos) }

        let zip = fm.temporaryDirectory.appendingPathComponent("jeopardy-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: zip) }
        // --norsrc: no AppleDouble (__MACOSX) clutter. Contents of `staging` land at the archive root.
        try ditto(["-c", "-k", "--norsrc", staging.path, zip.path])

        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.copyItem(at: zip, to: destination)
        return result.missingVideos
    }

    /// An extracted bundle: the decoded board plus the folder that holds its `Videos/`.
    /// Delete `root` when done.
    struct ExtractedBundle {
        var export: BoardExport
        var bundleRoot: URL
        var cleanupRoot: URL
    }

    static func extractBundle(at zipURL: URL) throws -> ExtractedBundle {
        let fm = FileManager.default
        let extracted = fm.temporaryDirectory.appendingPathComponent("jeopardy-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
        do {
            try ditto(["-x", "-k", zipURL.path, extracted.path])
            // board.json at the root, or inside the one folder a Finder "Compress" wraps it in.
            var root = extracted
            if !fm.fileExists(atPath: root.appendingPathComponent("board.json").path) {
                let children = (try? fm.contentsOfDirectory(at: extracted, includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: [.skipsHiddenFiles])) ?? []
                let folders = children.filter { $0.lastPathComponent != "__MACOSX" && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                if folders.count == 1, fm.fileExists(atPath: folders[0].appendingPathComponent("board.json").path) {
                    root = folders[0]
                } else {
                    throw BundleError.missingBoardJSON
                }
            }
            let data = try Data(contentsOf: root.appendingPathComponent("board.json"))
            return ExtractedBundle(export: try decodeBoard(from: data), bundleRoot: root, cleanupRoot: extracted)
        } catch {
            try? fm.removeItem(at: extracted)
            throw error
        }
    }

    /// Resolves "Videos/<name>" inside an extracted bundle to a real, plain file inside it. The
    /// archive is untrusted, so only the last path component is used and symlinks / escapes are refused.
    static func bundledVideo(named relativePath: String, in root: URL) -> URL? {
        let name = (relativePath as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else { return nil }
        let file = root.appendingPathComponent("Videos", isDirectory: true).appendingPathComponent(name)
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true,
              file.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else { return nil }
        return file
    }

    /// A zip starts with "PK\u{3}\u{4}" (or "PK\u{5}\u{6}" when empty).
    static func isZipFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 2)) ?? Data()
        return head == Data([0x50, 0x4B])
    }

    // MARK: - macOS file panels

    #if os(macOS)

    /// The "Format" popup in the Save panel: swaps the allowed type and the name's extension.
    private final class FormatChooser: NSObject {
        let panel: NSSavePanel
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        static let formats: [(title: String, type: UTType, ext: String)] = [
            ("Portable bundle (.zip): board + videos", .zip, "zip"),
            ("JSON only (.json): everything inline", .json, "json"),
        ]

        init(panel: NSSavePanel) {
            self.panel = panel
            super.init()
            popup.addItems(withTitles: Self.formats.map(\.title))
            popup.target = self
            popup.action = #selector(changed)
            changed()
        }

        var isZip: Bool { popup.indexOfSelectedItem == 0 }

        @objc func changed() {
            let format = Self.formats[popup.indexOfSelectedItem]
            panel.allowedContentTypes = [format.type]
            let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
            panel.nameFieldStringValue = (base.isEmpty ? "JeopardyBoard" : base) + "." + format.ext
        }

        var accessory: NSView {
            let label = NSTextField(labelWithString: "Format:")
            let stack = NSStackView(views: [label, popup])
            stack.orientation = .horizontal
            stack.spacing = 8
            stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
            return stack
        }
    }

    static func exportBoard(context: ModelContext) {
        let panel = NSSavePanel()
        panel.title = "Save Jeopardy Board"
        panel.nameFieldStringValue = "JeopardyBoard.zip"
        panel.canCreateDirectories = true
        let chooser = FormatChooser(panel: panel)
        panel.accessoryView = chooser.accessory

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var missing = 0
            if chooser.isZip {
                missing = try writeBundle(context: context, to: url)
            } else {
                guard let result = makeExport(context: context), let data = encodedData(from: result.export) else {
                    throw BundleError.notABoard
                }
                try data.write(to: url)
                missing = result.missingVideos
            }
            if missing > 0 {
                presentAlert(title: "Board Saved, With Missing Videos",
                             message: "\(missing) clue(s) refer to a video file that is no longer on this Mac. The board was saved without \(missing == 1 ? "it" : "them").")
            }
        } catch {
            presentAlert(title: "Couldn't Save Board", message: error.localizedDescription)
        }
    }

    /// Accepts a .zip bundle or a standalone .json (decided by the file's first bytes, not its
    /// extension). `onImported` runs only after the board was actually replaced, so the
    /// caller can reset match state that pointed at the old board's clues.
    static func importBoard(context: ModelContext, onImported: () -> Void = {}) {
        let panel = NSOpenPanel()
        panel.title = "Load Jeopardy Board"
        panel.allowedContentTypes = [.zip, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }

        var cleanup: URL?
        defer { if let cleanup { try? FileManager.default.removeItem(at: cleanup) } }
        do {
            let export: BoardExport
            var bundleRoot: URL?
            if isZipFile(at: url) {
                let bundle = try extractBundle(at: url)
                export = bundle.export
                bundleRoot = bundle.bundleRoot
                cleanup = bundle.cleanupRoot
            } else {
                export = try decodeBoard(from: try Data(contentsOf: url))
            }
            if applyImport(export, to: context, bundleRoot: bundleRoot) {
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
