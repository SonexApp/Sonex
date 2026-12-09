//
//  WishlistMatch.swift
//  SonexShared
//
//  SNX-98a / SNX-99: "same record" between a Wishlist entry and a record in
//  someone's collection. Mirrors the server check in `create_seller_offer`
//  (same MusicBrainz release, or the same title + artist with
//  lower(trim(...))), so the app only offers what the server will accept.
//

import Foundation

public enum WishlistMatch {
    /// `lower(trim(text))` as Postgres does it (trim removes spaces only).
    public static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: " ")).lowercased()
    }

    /// True when `a` and `b` are the same record by the server's rule.
    public static func isSameRecord(_ a: VinylEntry, _ b: VinylEntry) -> Bool {
        if let release = a.musicBrainzReleaseId, !release.isEmpty, release == b.musicBrainzReleaseId {
            return true
        }
        return normalized(a.title) == normalized(b.title) && normalized(a.artist) == normalized(b.artist)
    }

    /// The records in `collection` that match `wanted`.
    public static func matches(for wanted: VinylEntry, in collection: [VinylEntry]) -> [VinylEntry] {
        collection.filter { isSameRecord(wanted, $0) }
    }
}

/// SNX-98a: what the viewer can do with one record on someone else's Wishlist.
public enum WishlistRecordStatus: Equatable {
    /// The viewer owns matching records (outside their own Wishlist): they can offer to sell.
    case youOwnThis(matchCount: Int)
    /// It's on the viewer's own Wishlist too.
    case onYourWishlist
    /// Neither: the viewer can add it to their Wishlist.
    case notOwned

    /// Owning it wins over wishing for it.
    public static func of(_ record: VinylEntry, owned: [VinylEntry], wishlist: [VinylEntry]) -> WishlistRecordStatus {
        let count = WishlistMatch.matches(for: record, in: owned).count
        if count > 0 { return .youOwnThis(matchCount: count) }
        if wishlist.contains(where: { WishlistMatch.isSameRecord(record, $0) }) { return .onYourWishlist }
        return .notOwned
    }
}
