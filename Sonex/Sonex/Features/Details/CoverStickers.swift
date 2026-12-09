//
//  CoverStickers.swift
//  Sonex
//
//  SNX-67: round stickers on an album cover's top-left corner, like stickers
//  on a record's shrink-wrap. Used by the crate album stack and grid, Album
//  Details, and public crates opened from Discover posts.
//
//    Tagged   — the record has a Spin Tag linked
//    ForSale  — the record is listed for sale
//    Wishlist — the album is on the viewer's wishlist
//

import SwiftUI
import SonexShared

struct CoverStickers: View {
    let isTagged: Bool
    let isForSale: Bool
    let isWishlisted: Bool
    /// Sticker diameter in points; scale with the cover (≈ 12–14% of its width).
    var size: CGFloat = 32

    init(isTagged: Bool, isForSale: Bool, isWishlisted: Bool, size: CGFloat = 32) {
        self.isTagged = isTagged
        self.isForSale = isForSale
        self.isWishlisted = isWishlisted
        self.size = size
    }

    /// Stickers for a record's own state, plus whether it's on the viewer's wishlist.
    init(vinyl: VinylEntry, isWishlisted: Bool, size: CGFloat = 32) {
        self.init(isTagged: vinyl.isTagged, isForSale: vinyl.forSale,
                  isWishlisted: isWishlisted, size: size)
    }

    private var stickers: [(asset: String, label: String)] {
        var list: [(String, String)] = []
        if isWishlisted { list.append(("Wishlist", "On your wishlist")) }
        if isForSale { list.append(("ForSale", "For sale")) }
        if isTagged { list.append(("Tagged", "Spin Tag linked")) }
        return list
    }

    var body: some View {
        if !stickers.isEmpty {
            HStack(spacing: -size * 0.22) {          // slight overlap, like real stickers
                ForEach(stickers, id: \.asset) { sticker in
                    Image(sticker.asset)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: size, height: size)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stickers.map(\.label).joined(separator: ", "))
        }
    }
}

extension View {
    /// Places `CoverStickers` on the cover's top-left corner.
    func coverStickers(_ stickers: CoverStickers, inset: CGFloat = 8) -> some View {
        overlay(alignment: .topLeading) {
            stickers.padding(inset)
        }
    }
}

// MARK: - Record state helpers

extension VinylEntry {
    /// True when a Spin Tag is linked to this record.
    var isTagged: Bool {
        !(nfcTagHash ?? "").isEmpty
    }

    /// Identity for "same album" across different users' records: normalized
    /// title + artist (accents, case, punctuation and "&"/"and" ignored).
    var albumMatchKey: String {
        RecordSearchQuery.normalized(title) + "|" + RecordSearchQuery.normalized(artist)
    }
}

/// Shared look for album covers. Covers use near-square corners, like a
/// record sleeve (owner request, Nov 21: sharper than the old 12–14 pt).
enum CoverStyle {
    /// Square, like a real sleeve (owner, Dec 9: no rounding on covers).
    static let cornerRadius: CGFloat = 0
}
