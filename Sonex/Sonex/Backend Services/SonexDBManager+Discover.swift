//
//  SonexDBManager+Discover.swift
//  Sonex
//
//  Venue reports (SNX-62): users flag a record store / listening space /
//  dancing bar as permanently closed for the Sonex team to review.
//

import Foundation
import Supabase
import SonexShared

extension SonexDBManager {

    /// Files a "permanently closed" report for a venue post. Reporting twice is
    /// harmless: the second call is treated as success.
    func reportVenueClosed(postId: String) async throws {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }

        struct ReportPayload: Encodable {
            let post_id: String
            let reporter_id: String
            let reason: String
        }
        let payload = ReportPayload(post_id: postId,
                                    reporter_id: try await getCurrentSonexUserId(),
                                    reason: "closed_permanently")
        do {
            try await supabase.from("discover_post_reports").insert(payload).execute()
        } catch let error as PostgrestError where error.code == "23505" {
            return // already reported by this user
        }
    }

    /// Whether the signed-in user has already reported this venue as closed.
    func hasReportedVenueClosed(postId: String) async -> Bool {
        guard userID != nil, isOnline else { return false }
        struct Row: Decodable { let id: String }
        let rows: [Row]? = try? await supabase
            .from("discover_post_reports")
            .select("id")
            .eq("post_id", value: postId)
            .eq("reason", value: "closed_permanently")
            .limit(1)
            .execute()
            .value
        return !(rows ?? []).isEmpty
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
