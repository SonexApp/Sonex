//
//  SonexDBManager+QuickSwap.swift
//  Sonex
//
//  SNX-83 Quick Swap API. Every call resolves the acting user from
//  auth.uid() on the server (RSK-02); the client never sends its own id.
//  Migration: 20261201000100_snx83_quick_swap.sql.
//

import Foundation
import Supabase
import SonexShared

/// Who a scanned profile code belongs to (`peek_receive_token`).
struct ReceiveCodeOwner: Decodable, Sendable, Identifiable {
    let id: String
    let username: String
    let displayName: String?
    let avatarUrl: String?

    enum CodingKeys: String, CodingKey {
        case id = "user_id"
        case username
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
    }

    var name: String { displayName ?? username }
}

extension SonexDBManager {

    // MARK: Buyer's code (SNX-83c)

    /// A fresh 5-minute, single-use code. Older codes stop working.
    func createReceiveToken() async throws -> ReceiveToken {
        try requireExchangeSession()
        let rows: [ReceiveToken] = try await supabase.rpc("create_receive_token").execute().value
        guard let token = rows.first else { throw SonexDBError.externalServiceError("No code returned") }
        return token
    }

    /// Seller: who a scanned code belongs to, before sending. Throws for an
    /// expired code, your own code, or a blocked user.
    func peekReceiveToken(_ token: String) async throws -> ReceiveCodeOwner {
        try requireExchangeSession()
        nonisolated struct Params: Encodable, Sendable { let p_token: String }
        let rows: [ReceiveCodeOwner] = try await supabase
            .rpc("peek_receive_token", params: Params(p_token: token)).execute().value
        guard let owner = rows.first else { throw SonexDBError.externalServiceError("This code has expired") }
        return owner
    }

    // MARK: Seller (SNX-83e)

    /// The seller's listed records, for the cart.
    func fetchMyListedRecords() async throws -> [VinylEntry] {
        try requireExchangeSession()
        let me = try await getCurrentSonexUserId()
        return try await supabase
            .from("vinyl_entries")
            .select()
            .eq("owner_id", value: me)
            .eq("for_sale", value: true)
            .order("title")
            .execute()
            .value
    }

    func createQuickSwap(receiveToken: String, cart: QuickSwapCart) async throws -> Exchange {
        try await exchangeRPC("create_quick_swap",
                              params: CreateQuickSwapRPCParams(receiveToken: receiveToken, cart: cart))
    }

    func cancelQuickSwap(exchangeId: String) async throws -> Exchange {
        try await exchangeRPC("cancel_quick_swap", params: CompleteSwapRPCParams(exchangeId: exchangeId))
    }

    // MARK: Buyer (SNX-83f)

    func respondQuickSwap(exchangeId: String, action: QuickSwapAction) async throws -> Exchange {
        nonisolated struct Params: Encodable, Sendable { let p_exchange_id: String; let p_action: QuickSwapAction }
        return try await exchangeRPC("respond_quick_swap", params: Params(p_exchange_id: exchangeId, p_action: action))
    }

    /// Paid in person → the records move to the buyer's Unsorted crate.
    func completeQuickSwap(exchangeId: String) async throws -> Exchange {
        let exchange = try await exchangeRPC("complete_quick_swap", params: CompleteSwapRPCParams(exchangeId: exchangeId))
        await clearAllVinylEntriesCache()
        await clearCratesCache()
        notifyCollectionChanged()
        notifyProfileStatsChanged(otherUserId: exchange.sellerId)
        return exchange
    }

    // MARK: Reads

    /// The records in a Quick Swap, with their entries (read through RLS).
    func fetchQuickSwapItems(exchangeId: String) async throws -> [(item: QuickSwapItem, record: VinylEntry?)] {
        try requireExchangeSession()
        let items: [QuickSwapItem] = try await supabase
            .from("exchange_items")
            .select("id, exchange_id, vinyl_entry_id, price_cents")
            .eq("exchange_id", value: exchangeId)
            .order("created_at")
            .execute()
            .value
        let ids = items.compactMap(\.vinylEntryId)
        let records: [VinylEntry] = ids.isEmpty ? [] : try await supabase
            .from("vinyl_entries").select().in("id", values: ids).execute().value
        let byId = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        return items.map { ($0, $0.vinylEntryId.flatMap { byId[$0] }) }
    }

    /// Expires my lapsed Quick Swaps (frees their records). Cheap; run when
    /// the Exchanges tab loads.
    func sweepQuickSwaps() async {
        guard userID != nil, isOnline else { return }
        _ = try? await supabase.rpc("sweep_quick_swaps").execute()
    }
}
