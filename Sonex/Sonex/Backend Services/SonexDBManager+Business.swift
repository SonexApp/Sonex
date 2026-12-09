//
//  SonexDBManager+Business.swift
//  Sonex
//
//  Profile-side calls added Dec 9:
//    SNX-95 / SNX-97 venue claims by Business accounts (`business_claims`,
//      `submit_business_claim`, `discover_posts.claimed_by`)
//    SNX-98 another user's Wishlist and For Sale crates, and what the viewer
//      owns or wants from them
//    SNX-99 seller-initiated offers (`create_seller_offer`)
//
//  The server decides who may do what; these calls only ask.
//

import Foundation
import Supabase
import SonexShared

// MARK: - Venue claims (SNX-95 / SNX-97)

/// A row of `business_claims` the signed-in user filed (RLS: own rows only),
/// with the venue's title for the list.
struct BusinessClaim: Decodable, Identifiable, Sendable {
    enum Status: String, Decodable, Sendable {
        case pending, approved, denied

        var label: String {
            switch self {
            case .pending:  return "Waiting for review"
            case .approved: return "Approved"
            case .denied:   return "Not approved"
            }
        }
    }

    struct Venue: Decodable, Sendable {
        let title: String?
        let type: DiscoverPostType?
    }

    let id: String
    let postId: String
    let status: Status
    let createdAt: String?
    let venue: Venue?

    enum CodingKeys: String, CodingKey {
        case id, status
        case postId = "post_id"
        case createdAt = "created_at"
        case venue = "discover_posts"
    }
}

extension SonexDBManager {
    /// Venue post types a Business can claim (same list as `submit_business_claim`).
    static let claimableVenueTypes: [DiscoverPostType] = [.recordStore, .listeningSpace, .dancingBar]

    private func requireOnlineSession() throws {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }
    }

    /// Venue posts whose claim the team approved for `userId` (a `users.id`).
    func fetchClaimedVenues(userId: String) async throws -> [DiscoverPost] {
        try requireOnlineSession()
        return try await supabase
            .from("discover_posts")
            .select(DiscoverPost.selectWithLocation)
            .eq("claimed_by", value: userId)
            .order("title")
            .execute()
            .value
    }

    /// Unclaimed venue posts whose title contains `query` (all of them, A–Z,
    /// when the query is empty).
    func searchClaimableVenues(matching query: String) async throws -> [DiscoverPost] {
        try requireOnlineSession()
        var request = supabase
            .from("discover_posts")
            .select(DiscoverPost.selectWithLocation)
            .in("type", values: Self.claimableVenueTypes.map(\.rawValue))
            .is("claimed_by", value: nil)
            .eq("active", value: true)
        if let pattern = Self.containsPattern(query) {
            request = request.ilike("title", pattern: pattern)
        }
        return try await request.order("title").limit(25).execute().value
    }

    /// `%query%` with LIKE / PostgREST wildcards escaped; nil when empty.
    private static func containsPattern(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let escaped = trimmed
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
            .replacingOccurrences(of: "*", with: "")
        return escaped.isEmpty ? nil : "%\(escaped)%"
    }

    /// Files a claim for the team to review. The server checks the account is
    /// a Business, the venue is claimable and unclaimed, and the limits.
    func submitBusinessClaim(postId: String, businessPhone: String, fullName: String) async throws {
        try requireOnlineSession()
        nonisolated struct Params: Encodable, Sendable {
            let p_post_id: String
            let p_business_phone: String
            let p_full_name: String
        }
        try await supabase
            .rpc("submit_business_claim", params: Params(
                p_post_id: postId, p_business_phone: businessPhone, p_full_name: fullName))
            .execute()
    }

    /// The signed-in user's claims, newest first. Phone and name aren't read
    /// back: only the team needs them.
    func fetchMyBusinessClaims() async throws -> [BusinessClaim] {
        try requireOnlineSession()
        return try await supabase
            .from("business_claims")
            .select("id, post_id, status, created_at, discover_posts(title, type)")
            .order("created_at", ascending: false)
            .execute()
            .value
    }
}

// MARK: - Another user's Wishlist and For Sale crates (SNX-98)

/// One of another user's showcase crates with the records to show in it.
struct ShowcaseCrate: Identifiable {
    let crate: Crate
    let records: [VinylEntry]
    var id: String { crate.id }
    var isWishlist: Bool { crate.name == "Wishlist" }
}

/// The viewer's own records, split the way SNX-98a needs them.
struct ViewerRecordIndex {
    /// Records outside the viewer's Wishlist: what they could sell.
    var owned: [VinylEntry] = []
    /// Records on the viewer's Wishlist.
    var wishlist: [VinylEntry] = []

    func status(of record: VinylEntry) -> WishlistRecordStatus {
        WishlistRecordStatus.of(record, owned: owned, wishlist: wishlist)
    }
}

extension SonexDBManager {
    /// `userId`'s Wishlist and For Sale crates (in that order). For Sale shows
    /// only listed, priced records, like a Crate Drop (SNX-82).
    func fetchShowcaseCrates(ownerId userId: String) async throws -> [ShowcaseCrate] {
        try requireOnlineSession()
        let crates: [Crate] = try await supabase
            .from("crates")
            .select()
            .eq("owner_id", value: userId)
            .in("name", values: ["Wishlist", "For Sale"])
            .execute()
            .value
        var result: [ShowcaseCrate] = []
        for crate in crates.sorted(by: { $0.name == "Wishlist" && $1.name != "Wishlist" }) {
            let entries = try await fetchVinylEntries(inCrate: crate.id, forceRefresh: true)
            let records = crate.name == "For Sale"
                ? entries.filter { $0.forSale && ($0.askingPrice ?? 0) > 0 }
                : entries
            result.append(ShowcaseCrate(crate: crate, records: records))
        }
        return result
    }

    /// The signed-in user's records, split into Wishlist and everything else.
    func fetchViewerRecordIndex() async throws -> ViewerRecordIndex {
        try requireOnlineSession()
        let me = try await getCurrentSonexUserId()
        let wishlistId = try await resolveWishlistCrateId()

        struct Row: Decodable {
            struct CrateRef: Decodable { let crate_id: String }
            let entry: VinylEntry
            let crates: [CrateRef]
            enum CodingKeys: String, CodingKey { case vinyl_crates }
            init(from decoder: Decoder) throws {
                entry = try VinylEntry(from: decoder)
                crates = try decoder.container(keyedBy: CodingKeys.self)
                    .decodeIfPresent([CrateRef].self, forKey: .vinyl_crates) ?? []
            }
        }
        let rows: [Row] = try await supabase
            .from("vinyl_entries")
            .select("*, vinyl_crates(crate_id)")
            .eq("owner_id", value: me)
            .execute()
            .value

        var index = ViewerRecordIndex()
        for row in rows {
            if row.crates.contains(where: { $0.crate_id == wishlistId }) {
                index.wishlist.append(row.entry)
            } else {
                index.owned.append(row.entry)
            }
        }
        return index
    }

    /// SNX-98a "+ Wishlist": a copy of `record` (no grades, not for sale) on
    /// the signed-in user's Wishlist, the same way Album Details adds one.
    @discardableResult
    func addCopyToWishlist(_ record: VinylEntry) async throws -> VinylEntry {
        let wishlistId = try await resolveWishlistCrateId()
        return try await registerVinyl(
            title: record.title,
            artist: record.artist,
            crateId: wishlistId,
            musicBrainzReleaseId: record.musicBrainzReleaseId,
            label: record.label,
            year: record.year,
            pressing: record.pressing,
            format: record.format,
            coverArtUrl: record.coverArtUrl,
            catalogNumber: record.catalogNumber,
            matrixCode: record.matrixCode,
            barcode: record.barcode,
            releaseEdition: record.releaseEdition)
    }
}

// MARK: - Seller-initiated offers (SNX-99)

extension SonexDBManager {
    /// Offers one of the caller's records to `buyerId`, who has it on their
    /// Wishlist. The caller is the seller (server-side, never sent); the
    /// server checks ownership, the Wishlist match, blocks and the $2 minimum,
    /// and sets `last_actor_id` to the seller so it's the buyer's turn.
    func createSellerOffer(buyerId: String, sellingId: String, amount: Double, message: String?) async throws -> Exchange {
        nonisolated struct Params: Encodable, Sendable {
            let p_buyer_id: String
            let p_selling_id: String
            let p_offer_amt: Double
            let p_first_message: String?
        }
        let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await exchangeRPC("create_seller_offer", params: Params(
            p_buyer_id: buyerId, p_selling_id: sellingId, p_offer_amt: amount,
            p_first_message: (trimmed?.isEmpty ?? true) ? nil : trimmed))
    }
}

extension Exchange {
    /// SNX-99: the seller opened this exchange (an "Offer to sell") and the
    /// buyer hasn't answered yet. A buyer's offer always has the buyer as
    /// last actor at this stage.
    var isOpenSellerOffer: Bool {
        status == .offer && lastActorId != nil && lastActorId == sellerId
    }
}
