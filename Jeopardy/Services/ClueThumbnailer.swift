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
    /// Longest edge in pixels. 480 is sharp on a phone at 2-3x for a clue image
    /// and keeps the JPEG around tens of KB.
    static let maxPixelSize = 480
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
