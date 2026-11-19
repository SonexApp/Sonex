//
//  ExchangeModels.swift
//  SonexShared
//
//  Created as part of Exchanges + Messaging implementation.
//

import Foundation

// MARK: - Exchange
//
// Mirrors the `exchanges` table exactly:
//   selling_id   uuid  nullable — the seller's record being offered
//   buying_id    uuid  nullable — the buyer's record offered in return (nil for cash-only)

public struct Exchange: Codable, Identifiable, Hashable {
    public let id: String
    /// Nil only on completed rows whose user has since deleted their account (SNX-31).
    public let sellerId: String?
    public let buyerId: String?
    public let sellingId: String?   // nullable uuid — seller's record
    public let buyingId: String?    // nullable uuid — buyer's trade record; nil for cash-only
    public var status: ExchangeStatus
    public let offerAmt: Double?
    public let lastActorId: String?
    public let completedAt: String?
    public let updatedAt: String?
    public let updatedBy: String?

    public enum CodingKeys: String, CodingKey {
        case id
        case sellerId    = "seller_id"
        case buyerId     = "buyer_id"
        case sellingId   = "selling_id"
        case buyingId    = "buying_id"
        case status
        case offerAmt    = "offer_amt"
        case lastActorId = "last_actor_id"
        case completedAt = "completed_at"
        case updatedAt   = "updated_at"
        case updatedBy   = "updated_by"
    }

    public init(
        id: String,
        sellerId: String?,
        buyerId: String?,
        sellingId: String? = nil,
        buyingId: String? = nil,
        status: ExchangeStatus,
        offerAmt: Double? = nil,
        lastActorId: String? = nil,
        completedAt: String? = nil,
        updatedAt: String? = nil,
        updatedBy: String? = nil
    ) {
        self.id = id
        self.sellerId = sellerId
        self.buyerId = buyerId
        self.sellingId = sellingId
        self.buyingId  = buyingId
        self.status = status
        self.offerAmt = offerAmt
        self.lastActorId = lastActorId
        self.completedAt = completedAt
        self.updatedAt = updatedAt
        self.updatedBy = updatedBy
    }
}

// MARK: - ExchangeKind

/// The three offer kinds (D-24). Stored on completed rows as `exchange_kind` (REQ-34).
public enum ExchangeKind: String, Codable, Sendable {
    case swap           = "swap"
    case swapSweetener  = "swap_sweetener"
    case cashSale       = "cash_sale"
}

// MARK: - SonexMessage

public struct SonexMessage: Codable, Identifiable {
    public let id: String
    public let senderId: String
    public let recieverId: String   // matches the DB column spelling — do not "fix" it
    public let exchangeId: String
    public let body: String?
    public let isSystem: Bool
    public let createdAt: String

    public enum CodingKeys: String, CodingKey {
        case id
        case senderId    = "sender_id"
        case recieverId  = "reciever_id"
        case exchangeId  = "exchange_id"
        case body
        case isSystem    = "is_system"
        case createdAt   = "created_at"
    }

    public init(
        id: String,
        senderId: String,
        recieverId: String,
        exchangeId: String,
        body: String? = nil,
        isSystem: Bool = false,
        createdAt: String
    ) {
        self.id = id
        self.senderId = senderId
        self.recieverId = recieverId
        self.exchangeId = exchangeId
        self.body = body
        self.isSystem = isSystem
        self.createdAt = createdAt
    }
}

// MARK: - RPC Parameter Structs
//
// The acting user is never sent from the client: every exchange function
// resolves it server-side from auth.uid() (SNX-13 / RSK-02). Optional fields
// are omitted from the JSON when nil, which the DB defaults to NULL.

/// Actions accepted by `respond_to_exchange`.
public enum ExchangeAction: String, Codable, Sendable {
    case accept, reject
}

/// Input limits shared by the offer and counter forms. Kept in step with the
/// server checks in `validate_exchange_terms` and `messages_body_length`.
public enum ExchangeLimits {
    public static let maxCash: Double = 100_000
    /// Smallest cash-only offer (D-24 / Q-56). A sweetener on top of a record can be less.
    public static let minCashOnly: Double = 2
    public static let maxMessageLength = 2000

    /// Parses a user-entered cash amount, rounded to cents.
    /// Returns nil for empty, non-numeric, zero, negative or out-of-range input.
    public static func parseCash(_ text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value.isFinite, value > 0, value <= maxCash else { return nil }
        return (value * 100).rounded() / 100
    }
}

/// Terms of an exchange: the seller's record, plus the buyer's optional
/// trade record and optional cash amount.
public struct ExchangeTerms: Equatable, Sendable {
    public var sellingId: String
    public var buyingId: String?
    public var offerAmt: Double?

    public init(sellingId: String, buyingId: String? = nil, offerAmt: Double? = nil) {
        self.sellingId = sellingId
        self.buyingId = buyingId
        self.offerAmt = offerAmt
    }

    public init(of exchange: Exchange) {
        self.init(sellingId: exchange.sellingId ?? "", buyingId: exchange.buyingId, offerAmt: exchange.offerAmt)
    }

    /// Mirrors `validate_exchange_terms`: the buyer puts up a record, cash, or
    /// both, and a cash-only offer is at least `ExchangeLimits.minCashOnly`.
    public var isValid: Bool {
        let cash = offerAmt ?? 0
        return !sellingId.isEmpty
            && sellingId != buyingId
            && cash >= 0
            && (buyingId != nil ? true : cash >= ExchangeLimits.minCashOnly)
    }

    /// The D-24 kind these terms make.
    public var kind: ExchangeKind {
        if buyingId == nil { return .cashSale }
        return (offerAmt ?? 0) > 0 ? .swapSweetener : .swap
    }
}

public struct CreateExchangeRPCParams: Encodable, Sendable {
    public let p_seller_id: String
    public let p_selling_id: String
    public let p_buying_id: String?
    public let p_offer_amt: Double?
    public let p_first_message: String?

    public init(sellerId: String, terms: ExchangeTerms, firstMessage: String?) {
        p_seller_id = sellerId
        p_selling_id = terms.sellingId
        p_buying_id = terms.buyingId
        p_offer_amt = terms.offerAmt
        p_first_message = firstMessage
    }
}

public struct SubmitCounterRPCParams: Encodable, Sendable {
    public let p_exchange_id: String
    public let p_selling_id: String
    public let p_buying_id: String?
    public let p_offer_amt: Double?

    public init(exchangeId: String, terms: ExchangeTerms) {
        p_exchange_id = exchangeId
        p_selling_id = terms.sellingId
        p_buying_id = terms.buyingId
        p_offer_amt = terms.offerAmt
    }
}

public struct RespondToExchangeRPCParams: Encodable, Sendable {
    public let p_exchange_id: String
    public let p_action: ExchangeAction

    public init(exchangeId: String, action: ExchangeAction) {
        p_exchange_id = exchangeId
        p_action = action
    }
}

public struct CompleteSwapRPCParams: Encodable, Sendable {
    public let p_exchange_id: String

    public init(exchangeId: String) {
        p_exchange_id = exchangeId
    }
}
