//
//  SonexDBManager+Discover.swift
//  Sonex
//
//  Discover helpers: the nearby-posts query with radius and Following
//  filters (SNX-103/104), live post updates (SNX-22) and wishlist matching
//  (SNX-67). Venue "permanently closed" reports moved to
//  SonexDBManager+Safety.swift (stored in `reports`, SNX-29).
//

import Foundation
import Supabase
import SonexShared

// MARK: - Nearby posts (SNX-66, SNX-103, SNX-104)

extension SonexDBManager {
    /// The nearest active, unexpired posts to `location`, closest first.
    ///
    /// Every limit is the server's (`nearby_discover_posts`), from the caller's
    /// `is_signature`: the radius is clamped to 250 m to the tier cap (5 km
    /// Signature, 10 km free), the row count is capped, `types` is ignored for
    /// free members, and `followingOnly` keeps only authors the caller follows.
    func fetchNearbyDiscoverPosts(near location: SonexShared.SonexLocation,
                                  types: [DiscoverPostType]? = nil,
                                  radiusMeters: Double? = nil,
                                  followingOnly: Bool = false) async throws -> [DiscoverPost] {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { return [] }

        nonisolated struct NearbyParams: Encodable, Sendable {
            let p_latitude: Double
            let p_longitude: Double
            let p_types: [String]?
            let p_radius_m: Double?
            let p_following_only: Bool
        }
        return try await supabase
            .rpc("nearby_discover_posts", params: NearbyParams(
                p_latitude: location.latitude,
                p_longitude: location.longitude,
                p_types: types?.map(\.rawValue),
                p_radius_m: radiusMeters,
                p_following_only: followingOnly))
            .select(DiscoverPost.selectWithLocation)
            .execute()
            .value
    }
}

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
