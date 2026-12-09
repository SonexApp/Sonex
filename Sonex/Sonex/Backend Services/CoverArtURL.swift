//
//  CoverArtURL.swift
//  Sonex
//
//  Cover Art Archive `/front` links point at the full-size original, which
//  can be huge (one cover in the collection is an 18.5 MB PNG) and loads
//  slowly or not at all on a phone. CAA also serves sized thumbnails, so
//  display code asks for those instead. Stored URLs are left unchanged.
//

import Foundation

nonisolated enum CoverArtURL {
    /// Thumbnail edge length for on-screen covers (CAA offers 250, 500, 1200).
    static let displaySize = 500

    /// The URL to load for display: CAA front/back images at `displaySize`,
    /// anything else unchanged.
    static func display(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty, var components = URLComponents(string: raw) else { return nil }
        if components.host == "coverartarchive.org",
           components.path.hasSuffix("/front") || components.path.hasSuffix("/back") {
            components.path += "-\(displaySize)"
        }
        return components.url
    }
}
