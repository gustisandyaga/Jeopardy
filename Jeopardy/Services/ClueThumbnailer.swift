//
//  ClueThumbnailer.swift
//  Jeopardy
//
//  Shrinks a clue image to a small JPEG for `CluePromptDTO.imageThumbnailData`.
//  The wire carries a preview, never the original (which may be megabytes),
//  and never video or audio at all. Uses ImageIO, so it has no AppKit
//  dependency and works on any data ImageIO can read.
//

import Foundation
import ImageIO

enum ClueThumbnailer {
    /// Longest edge in pixels. 1024 lets the phone's pinch-to-zoom viewer show real detail on a
    /// full-width image (it was 480, which just blurred when zoomed); it costs roughly 25 KB ->
    /// 100 KB per snapshot that carries an image, sent to each phone when anything changes.
    static let maxPixelSize = 1024
    static let jpegQuality = 0.6

    static func jpegThumbnail(from data: Data,
                              maxPixelSize: Int = ClueThumbnailer.maxPixelSize,
                              quality: Double = ClueThumbnailer.jpegQuality) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // honour EXIF orientation
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(
            destination, image,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
