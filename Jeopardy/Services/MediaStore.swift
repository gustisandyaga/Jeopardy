//
//  MediaStore.swift
//  Jeopardy
//
//  Copies host-selected video files into the app's own Application Support
//  folder so they keep working after the security-scoped fileImporter access
//  ends and across future launches. Only the resulting filename is stored on
//  the Clue model (see Clue.videoFileName); this type resolves that filename
//  back to a full URL.
//
//  Attaching a video
//   - Up to `directCopyLimit` (8 MB): a plain, fast copy, container kept as it is.
//   - Larger: transcoded to .mp4 with AVAssetExportSession at the smallest preset that
//     doesn't upscale (720p for a source that fits 1280x720, otherwise 1080p), reporting
//     progress, cancellable. The result is only kept if it is actually smaller; if the
//     export can't run (unsupported codec, export error) the original is stored as it
//     is and `VideoImport.fallbackReason` says why, so a failure never loses the clip.
//   - The export is written to a temp file and moved into place, so nothing partial ever
//     appears in the Videos folder (and the orphan sweep can't catch a half-written file).
//
//  `pruneOrphanedVideos` deletes files in the Videos folder that no clue references.
//

import Foundation
import AVFoundation

enum MediaStore {

    // MARK: - Locations

    static var videosDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Jeopardy/Videos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func url(for filename: String) -> URL {
        videosDirectory.appendingPathComponent(filename)
    }

    // MARK: - Importing a video

    /// Files up to this size are copied as they are.
    static let directCopyLimit: Int64 = 8 * 1024 * 1024

    struct VideoImport: Equatable {
        var filename: String
        var wasTranscoded: Bool
        var originalBytes: Int64
        var storedBytes: Int64
        /// Set when a large file was stored as-is because compressing it failed or didn't help.
        var fallbackReason: String?
    }

    enum VideoImportError: LocalizedError {
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let detail): return detail
            }
        }
    }

    /// The smallest preset that never upscales: 720p when the (rotation-corrected) source already
    /// fits 1280x720 in either orientation, else 1080p (which scales anything larger down to fit).
    nonisolated static func exportPreset(forDisplaySize size: CGSize) -> String {
        let longSide = max(abs(size.width), abs(size.height))
        let shortSide = min(abs(size.width), abs(size.height))
        return longSide <= 1280 && shortSide <= 720 ? AVAssetExportPreset1280x720 : AVAssetExportPreset1920x1080
    }

    /// Copies, or compresses then stores, the video at `sourceURL` and returns the new managed
    /// filename. `onProgress` gets 0...1 while compressing (never called for a direct copy).
    /// Throws `CancellationError` if the task is cancelled; nothing is left behind in that case.
    static func importVideo(
        from sourceURL: URL,
        onProgress: @escaping @MainActor (Double) -> Void = { _ in }
    ) async throws -> VideoImport {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        guard let attributes = try? fm.attributesOfItem(atPath: sourceURL.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value else {
            throw VideoImportError.unreadable("\"\(sourceURL.lastPathComponent)\" couldn't be read.")
        }

        if size <= directCopyLimit {
            let filename = try copyIntoStore(sourceURL)
            return VideoImport(filename: filename, wasTranscoded: false, originalBytes: size, storedBytes: size, fallbackReason: nil)
        }

        let temp = fm.temporaryDirectory.appendingPathComponent("jeopardy-export-\(UUID().uuidString).mp4")
        defer { try? fm.removeItem(at: temp) }

        let failure: String
        do {
            try await transcode(sourceURL, to: temp, onProgress: onProgress)
            let outSize = ((try? fm.attributesOfItem(atPath: temp.path))?[.size] as? NSNumber)?.int64Value ?? Int64.max
            if outSize < size {
                let filename = UUID().uuidString + ".mp4"
                try fm.moveItem(at: temp, to: url(for: filename))
                return VideoImport(filename: filename, wasTranscoded: true, originalBytes: size, storedBytes: outSize, fallbackReason: nil)
            }
            failure = "Compressing didn't make it smaller, so the original was kept."
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            failure = "It couldn't be compressed (\(error.localizedDescription)), so the original was kept."
        }
        try Task.checkCancellation()
        let filename = try copyIntoStore(sourceURL)
        return VideoImport(filename: filename, wasTranscoded: false, originalBytes: size, storedBytes: size, fallbackReason: failure)
    }

    private struct TranscodeError: LocalizedError {
        var errorDescription: String?
    }

    private static func transcode(
        _ source: URL, to destination: URL,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw TranscodeError(errorDescription: "it has no video track")
        }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let preset = exportPreset(forDisplaySize: natural.applying(transform))

        guard await AVAssetExportSession.compatibility(ofExportPreset: preset, with: asset, outputFileType: .mp4) else {
            throw TranscodeError(errorDescription: "its format can't be converted to MP4")
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw TranscodeError(errorDescription: "the export couldn't start")
        }
        session.shouldOptimizeForNetworkUse = true

        onProgress(0)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await session.export(to: destination, as: .mp4) }
            group.addTask {
                for await state in session.states(updateInterval: 0.2) {
                    if case .exporting(let progress) = state {
                        await onProgress(progress.fractionCompleted)
                    }
                }
            }
            try await group.waitForAll()
        }
        try Task.checkCancellation()
        onProgress(1)
    }

    /// Copies a file into the Videos folder under a fresh UUID name, keeping its extension.
    @discardableResult
    static func copyIntoStore(_ sourceURL: URL) throws -> String {
        let ext = sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension.lowercased()
        let filename = UUID().uuidString + "." + ext
        try FileManager.default.copyItem(at: sourceURL, to: url(for: filename))
        return filename
    }

    /// Writes raw video bytes (e.g. decoded from a board-save file) as a new
    /// managed video file and returns the resulting filename.
    static func writeVideoData(_ data: Data, fileExtension: String) -> String? {
        let ext = fileExtension.isEmpty ? "mov" : fileExtension
        let filename = UUID().uuidString + "." + ext
        let destination = videosDirectory.appendingPathComponent(filename)
        do {
            try data.write(to: destination)
            return filename
        } catch {
            print("MediaStore: failed to write video data — \(error.localizedDescription)")
            return nil
        }
    }

    static func deleteVideo(filename: String?) {
        guard let filename else { return }
        let url = videosDirectory.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Orphans

    /// Deletes files in the Videos folder whose names are not in `referenced`, and returns how many.
    /// Only plain files directly inside the folder are touched, and anything modified within
    /// `minimumAge` seconds is spared (a video attached in an editor that hasn't saved yet is not
    /// referenced by any clue). Run it at launch, when no editor is open.
    @discardableResult
    static func pruneOrphanedVideos(keeping referenced: Set<String>, minimumAge: TimeInterval = 3600, now: Date = Date()) -> Int {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: videosDirectory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return 0
        }
        var removed = 0
        for url in urls where !referenced.contains(url.lastPathComponent) {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            if let modified = values.contentModificationDate, now.timeIntervalSince(modified) < minimumAge { continue }
            if (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }
}
