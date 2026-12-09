//
//  GeneratedSleeve.swift
//  Sonex
//
//  SNX-100: records without a cover photo get a generated sleeve, rendered on
//  the phone and uploaded as the record's custom cover. Uploaded files are
//  named with `marker`, so other screens (Album Details, SNX-102) can tell a
//  generated sleeve from a real photo and ask for front / back photos.
//

import SwiftUI

nonisolated enum GeneratedSleeve {
    /// Every generated sleeve's Storage file name starts with this.
    static let marker = "generated-sleeve-"

    /// True when `url` points at a generated sleeve (not a real cover photo).
    static func isGenerated(_ url: String?) -> Bool {
        guard let url else { return false }
        return url.contains(marker)
    }
}

// MARK: - Rendering

extension GeneratedSleeve {
    /// Rendered size in pixels (square).
    static let pixelSize: CGFloat = 1200

    /// The Storage file name for a record's sleeve. Includes a timestamp so a
    /// regenerated sleeve never hits a stale cached image.
    static func fileName(forRecord recordId: String, at date: Date = Date()) -> String {
        "\(marker)\(recordId.lowercased())-\(Int(date.timeIntervalSince1970)).jpg"
    }

    /// Draws the record's sleeve at 1200 × 1200 and encodes it as JPEG. The
    /// image is drawn on the phone, so it carries no location metadata.
    @MainActor
    static func jpegData(title: String, artist: String, recordId: String) -> Data? {
        let art = GeneratedSleeveArt(title: title, artist: artist, recordId: recordId)
            .frame(width: pixelSize, height: pixelSize)
        let renderer = ImageRenderer(content: art)
        renderer.scale = 1
        renderer.isOpaque = true
        return renderer.uiImage?.jpegData(compressionQuality: 0.85)
    }
}
