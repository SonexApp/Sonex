//
//  SonexDBManager+Discover.swift
//  Sonex
//
//  Discover helpers: live post updates (SNX-22) and wishlist matching
//  (SNX-67). Venue "permanently closed" reports moved to
//  SonexDBManager+Safety.swift (stored in `reports`, SNX-29).
//

import Foundation
import Supabase
import SonexShared

// MARK: - Live updates (SNX-22)

extension SonexDBManager {
    /// Unsubscribed channel for the public "discover-posts" broadcast. Payloads
    /// carry only post id / type / op; the caller re-fetches.
    func discoverPostsChannel() -> RealtimeChannelV2 {
        supabase.channel("discover-posts")
    }
}

// MARK: - Wishlist matching (SNX-67)

extension SonexDBManager {
    /// The signed-in user's wishlist as album match keys (normalized title +
    /// artist), for marking the same album in someone else's crate. Empty when
    /// the wishlist can't be loaded; stickers are decoration, never an error.
    func wishlistAlbumKeys() async -> Set<String> {
        guard let crateId = try? await resolveWishlistCrateId(),
              let entries = try? await fetchVinylEntries(inCrate: crateId) else { return [] }
        return Set(entries.map(\.albumMatchKey))
    }
}
