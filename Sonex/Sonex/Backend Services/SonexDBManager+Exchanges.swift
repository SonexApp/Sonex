//
//  SonexDBManager+Exchanges.swift
//  SonexShared
//
//  Exchanges + Messaging API surface — built against migration 001_exchanges_messaging.sql.
//  Follow-on screens (ActiveExchangeView, MakeOfferSheet, etc.) consume these methods.
//

import Foundation
import Supabase
import SonexShared

// MARK: - Exchanges

extension SonexDBManager {

    /// Shared preflight for every exchange call: signed in and online.
    /// The acting user is resolved server-side from `auth.uid()`; the client
    /// never sends its own user id to an exchange function (SNX-13 / RSK-02).
    private func requireExchangeSession() throws {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }
    }

    /// Calls an exchange RPC that returns the updated `exchanges` row.
    private func exchangeRPC(_ name: String, params: some Encodable & Sendable) async throws -> Exchange {
        try requireExchangeSession()
        return try await supabase.rpc(name, params: params).execute().value
    }

    // MARK: 3.1 Create

    /// Create a new offer. The caller is always the buyer.
    ///
    /// - `sellerId` — owner of the record being sought (`terms.sellingId`).
    /// - `terms`    — the seller's record, plus the buyer's trade record and/or cash.
    func createExchange(sellerId: String, terms: ExchangeTerms, firstMessage: String? = nil) async throws -> Exchange {
        let exchange = try await exchangeRPC(
            "create_exchange",
            params: CreateExchangeRPCParams(sellerId: sellerId, terms: terms, firstMessage: firstMessage)
        )
        #if DEBUG
        print("✅ [createExchange] Created exchange \(exchange.id)")
        #endif
        return exchange
    }

    // MARK: 3.2 Counter

    /// Submit a counter-offer with the complete new terms (SNX-10).
    func submitCounter(exchangeId: String, terms: ExchangeTerms) async throws -> Exchange {
        try await exchangeRPC(
            "submit_counter",
            params: SubmitCounterRPCParams(exchangeId: exchangeId, terms: terms)
        )
    }

    // MARK: 3.3 Accept / Reject / Confirm

    func respondToExchange(exchangeId: String, action: ExchangeAction) async throws -> Exchange {
        try await exchangeRPC(
            "respond_to_exchange",
            params: RespondToExchangeRPCParams(exchangeId: exchangeId, action: action)
        )
    }

    // MARK: 3.4 Complete

    /// Completes a confirmed exchange at the meetup. Server-side this transfers
    /// ownership, files each record in its new owner's Unsorted crate and closes
    /// any other open offers on those records (SNX-11).
    func completeSwap(exchangeId: String) async throws -> Exchange {
        let exchange = try await exchangeRPC(
            "complete_swap",
            params: CompleteSwapRPCParams(exchangeId: exchangeId)
        )
        // Ownership and crate membership changed server-side.
        await clearAllVinylEntriesCache()
        await clearCratesCache()
        return exchange
    }

    // MARK: 3.5 Reads

    /// All non-terminal exchanges where the current user is either seller or buyer,
    /// sorted by most recently updated. Used by ExchangeTabView's Active Exchanges section.
    func fetchActiveExchanges() async throws -> [Exchange] {
        try requireExchangeSession()

        let me = try await getCurrentSonexUserId()
        print("🔍 [fetchActiveExchanges] Fetching for sonexUserId=\(me)")

        // Fetch the raw response data first so we can log exactly what
        // Supabase returned before attempting to decode. This makes decode
        // failures visible in the console instead of silently swallowing them.
        let response = try await supabase
            .from("exchanges")
            .select()
            .or("seller_id.eq.\(me),buyer_id.eq.\(me)")
            .neq("status", value: "swapped")
            .neq("status", value: "rejected")
            .order("updated_at", ascending: false)
            .execute()

        // Log the raw JSON so decode mismatches are immediately obvious.
        #if DEBUG
        if let rawString = String(data: response.data, encoding: .utf8) {
            print("📦 [fetchActiveExchanges] Raw JSON (\(response.data.count) bytes): \(rawString.prefix(800))")
        }
        #endif

        do {
            // Exchange has explicit CodingKeys with snake_case raw values, so
            // the decoder must NOT also apply convertFromSnakeCase — doing both
            // causes double-conversion (seller_id → sellerId, then no match
            // against the "seller_id" CodingKey raw value → keyNotFound).
            let decoder = JSONDecoder()
            let exchanges = try decoder.decode([Exchange].self, from: response.data)
            #if DEBUG
            print("✅ [fetchActiveExchanges] Decoded \(exchanges.count) exchange(s)")
            #endif
            return exchanges
        } catch {
            print("❌ [fetchActiveExchanges] Decode error: \(error)")
            throw error
        }
    }

    /// Friends' completed swaps feed for the ExchangeTabView social section.
    func fetchFriendsRecentSwaps(limit: Int = 20) async throws -> [Exchange] {
        try requireExchangeSession()

        let me = try await getCurrentSonexUserId()

        let friendships: [Friendship] = try await supabase
            .from("friendships")
            .select()
            .or("requester_id.eq.\(me),addressee_id.eq.\(me)")
            .in("status", value: ["following", "accepted"])
            .execute()
            .value

        // Friendship uses requesterID / addresseeID (optional UserID? aka UUID?)
        // Convert each UUID to its lowercased string so we can compare against
        // `me` (a String) and interpolate safely into the Supabase filter clause.
        let friendIds = Set(
            friendships.flatMap {
                [$0.requesterID, $0.addresseeID].compactMap { $0?.uuidString.lowercased() }
            }
        ).filter { $0 != me }

        guard !friendIds.isEmpty else { return [] }

        let orClause = friendIds
            .map { "seller_id.eq.\($0),buyer_id.eq.\($0)" }
            .joined(separator: ",")

        let exchanges: [Exchange] = try await supabase
            .from("exchanges")
            .select()
            .eq("status", value: "swapped")
            .or(orClause)
            .order("completed_at", ascending: false)
            .limit(limit)
            .execute()
            .value
        return exchanges
    }

    /// Batch-fetch both vinyl records for an exchange in a single query.
    /// Returns a tuple of `(sold: VinylEntry?, bought: VinylEntry?)` keyed
    /// by `sellingId` → `sold` and `buyingId` → `bought`.
    func hydratedRecords(for exchange: Exchange) async throws -> (sold: VinylEntry?, bought: VinylEntry?) {
        let ids = [exchange.sellingId, exchange.buyingId].compactMap { $0 }
        guard !ids.isEmpty else { return (nil, nil) }
        let rows: [VinylEntry] = try await supabase
            .from("vinyl_entries")
            .select()
            .in("id", value: ids)
            .execute()
            .value
        let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        return (
            sold:  exchange.sellingId.flatMap { byId[$0] },
            bought: exchange.buyingId.flatMap { byId[$0] }
        )
    }

    /// Fetch all messages for an exchange, ordered oldest-first for display.
    func fetchMessages(exchangeId: String) async throws -> [SonexMessage] {
        try requireExchangeSession()

        print("🔍 [fetchMessages] exchangeId=\(exchangeId)")

        let response = try await supabase
            .from("messages")
            .select()
            .eq("exchange_id", value: exchangeId)
            .order("created_at", ascending: true)
            .execute()

        #if DEBUG
        if let rawString = String(data: response.data, encoding: .utf8) {
            print("📦 [fetchMessages] Raw JSON (\(response.data.count) bytes): \(rawString.prefix(600))")
        }
        #endif

        do {
            // SonexMessage has explicit CodingKeys — do not also use
            // convertFromSnakeCase or every key will fail to match.
            let decoder = JSONDecoder()
            let messages = try decoder.decode([SonexMessage].self, from: response.data)
            print("✅ [fetchMessages] Decoded \(messages.count) message(s)")
            return messages
        } catch {
            print("❌ [fetchMessages] Decode error: \(error)")
            throw error
        }
    }

    // MARK: 3.6 Send message

    /// Insert a plain chat message. RLS on the `messages` table handles authorization.
    func sendMessage(exchangeId: String, recieverId: String, body: String) async throws {
        try requireExchangeSession()

        let senderId = try await getCurrentSonexUserId()

        struct MessagePayload: Codable {
            let sender_id: String
            let reciever_id: String     // matches DB column spelling
            let exchange_id: String
            let body: String
            let is_system: Bool
        }

        do {
            try await supabase
                .from("messages")
                .insert(MessagePayload(
                    sender_id: senderId,
                    reciever_id: recieverId,
                    exchange_id: exchangeId,
                    body: body,
                    is_system: false
                ))
                .execute()
            print("✅ [sendMessage] Message inserted successfully")
        } catch {
            print("❌ [sendMessage] Insert failed: \(error)")
            throw error
        }
    }

    // MARK: 3.7 fetchExchangeHistory (replaces stale implementation)

    /// Full history of exchanges involving the current user (all statuses),
    /// sorted by most recently completed then most recently updated.
    /// Replaces the old implementation that incorrectly referenced `record_ids`/`total_price`.
    func fetchExchangeHistory() async throws -> [Exchange] {
        try requireExchangeSession()

        let me = try await getCurrentSonexUserId()
        let exchanges: [Exchange] = try await supabase
            .from("exchanges")
            .select()
            .or("seller_id.eq.\(me),buyer_id.eq.\(me)")
            .order("completed_at", ascending: false, nullsFirst: false)
            .order("updated_at", ascending: false)
            .execute()
            .value
        return exchanges
    }

    // MARK: 3.8 Realtime channels

    /// Returns an unsubscribed Realtime channel scoped to a single exchange's messages.
    /// The caller is responsible for subscribing and unsubscribing.
    func messagesChannel(for exchangeId: String) -> RealtimeChannelV2 {
        supabase.channel("exchange-messages-\(exchangeId)")
    }

    /// Returns an unsubscribed Realtime channel that watches status changes on one exchange.
    func exchangeStatusChannel(for exchangeId: String) -> RealtimeChannelV2 {
        supabase.channel("exchange-status-\(exchangeId)")
    }

    /// Returns an unsubscribed Realtime channel filtered to the current user's exchanges
    /// by a single column role (`"seller_id"` or `"buyer_id"`).
    /// ExchangeTabView opens two of these — one per role — because Realtime
    /// Postgres Changes filters are single-column.
    func myExchangesChannel(role: String) -> RealtimeChannelV2 {
        supabase.channel("my-exchanges-\(role)")
    }

    /// Returns an unsubscribed Realtime channel that watches the `messages` table
    /// for rows addressed to the current user (`reciever_id`).
    /// ExchangeTabView uses this to refresh on new inbound messages.
    func myMessagesChannel() -> RealtimeChannelV2 {
        supabase.channel("my-messages")
    }

    // MARK: 3.9 Device token registration

    /// Register (or refresh) the device's APNs token for push notifications.
    /// Call this from the `didRegisterForRemoteNotificationsWithDeviceToken` delegate method.
    func registerDeviceToken(_ apnsToken: String, environment: String = "production") async throws {
        try requireExchangeSession()

        let sonexUserId = try await getCurrentSonexUserId()
        let payload = DeviceTokenPayload(
            user_id: sonexUserId,
            apns_token: apnsToken,
            environment: environment
        )
        try await supabase
            .from("device_tokens")
            .upsert(payload, onConflict: "apns_token")
            .execute()
        print("✅ [registerDeviceToken] Registered device token for push")
    }
}
