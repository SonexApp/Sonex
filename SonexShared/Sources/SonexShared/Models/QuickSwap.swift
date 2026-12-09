//
//  QuickSwap.swift
//  SonexShared
//
//  SNX-83 Quick Swap (CR-004): a seller rings up one or more listed records
//  and sends them to the buyer in front of them. v1 is cash only (Q-56): the
//  buyer confirms, pays in person, and taps Complete. Money is integer cents
//  (SCH-01); the server recomputes the total and enforces the same rules.
//

import Foundation

/// A record in a Quick Swap (`exchange_items` row).
public struct QuickSwapItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let exchangeId: String
    public let vinylEntryId: String?
    public let priceCents: Int

    public enum CodingKeys: String, CodingKey {
        case id
        case exchangeId   = "exchange_id"
        case vinylEntryId = "vinyl_entry_id"
        case priceCents   = "price_cents"
    }

    public init(id: String, exchangeId: String, vinylEntryId: String?, priceCents: Int) {
        self.id = id
        self.exchangeId = exchangeId
        self.vinylEntryId = vinylEntryId
        self.priceCents = priceCents
    }
}

/// The seller's cart before it's sent.
public struct QuickSwapCart: Equatable, Sendable {
    public struct Line: Equatable, Sendable, Identifiable {
        public let vinylEntryId: String
        public var priceCents: Int
        public var id: String { vinylEntryId }

        public init(vinylEntryId: String, priceCents: Int) {
            self.vinylEntryId = vinylEntryId
            self.priceCents = priceCents
        }
    }

    public static let minTotalCents = 200            // $2, the cash-sale rule (PM-01)
    public static let maxTotalCents = 10_000_000     // $100,000 (ExchangeLimits.maxCash)
    public static let maxLines = 25

    public private(set) var lines: [Line] = []

    public init(lines: [Line] = []) { self.lines = lines }

    public var totalCents: Int { lines.reduce(0) { $0 + $1.priceCents } }
    public var isEmpty: Bool { lines.isEmpty }

    public func contains(_ vinylEntryId: String) -> Bool { lines.contains { $0.vinylEntryId == vinylEntryId } }

    /// Adds a record at its listed price, or removes it if it's already in.
    public mutating func toggle(_ vinylEntryId: String, listedPrice: Double?) {
        if let i = lines.firstIndex(where: { $0.vinylEntryId == vinylEntryId }) {
            lines.remove(at: i)
        } else if lines.count < Self.maxLines {
            lines.append(Line(vinylEntryId: vinylEntryId, priceCents: Self.cents(listedPrice ?? 0)))
        }
    }

    /// Sets one line's price for this sale only (the listing keeps its price).
    public mutating func setPrice(_ cents: Int, for vinylEntryId: String) {
        guard let i = lines.firstIndex(where: { $0.vinylEntryId == vinylEntryId }) else { return }
        lines[i].priceCents = max(0, min(cents, Self.maxTotalCents))
    }

    /// Why the cart can't be sent yet, or nil when it can.
    public var problem: String? {
        if lines.isEmpty { return "Add at least one record." }
        if lines.count > Self.maxLines { return "A Quick Swap holds up to \(Self.maxLines) records." }
        if totalCents < Self.minTotalCents { return "The total must be at least $2." }
        if totalCents > Self.maxTotalCents { return "The total can be at most $100,000." }
        return nil
    }

    public var isValid: Bool { problem == nil }

    /// Dollars → cents, rounded to the nearest cent.
    public static func cents(_ dollars: Double) -> Int {
        guard dollars.isFinite, dollars > 0 else { return 0 }
        return Int((dollars * 100).rounded())
    }

    /// "$12.50"
    public static func format(cents: Int) -> String {
        String(format: "$%d.%02d", cents / 100, cents % 100)
    }

    /// Parses a price typed by the seller ("12", "12.5", "$1,200.00").
    public static func parseCents(_ text: String) -> Int? {
        let cleaned = text.replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite, value >= 0,
              value * 100 <= Double(maxTotalCents) else { return nil }
        return Int((value * 100).rounded())
    }
}

// MARK: - RPC parameters

public struct CreateQuickSwapRPCParams: Encodable, Sendable {
    public struct Item: Encodable, Sendable {
        public let vinyl_entry_id: String
        public let price_cents: Int
    }
    public let p_receive_token: String
    public let p_items: [Item]
    public let p_total_cents: Int

    public init(receiveToken: String, cart: QuickSwapCart) {
        p_receive_token = receiveToken
        p_items = cart.lines.map { Item(vinyl_entry_id: $0.vinylEntryId, price_cents: $0.priceCents) }
        p_total_cents = cart.totalCents
    }
}

public enum QuickSwapAction: String, Encodable, Sendable {
    case confirm, decline
}

/// `create_receive_token` result: the buyer's short-lived code.
public struct ReceiveToken: Decodable, Sendable, Equatable {
    public let token: String
    public let expiresAt: String

    public enum CodingKeys: String, CodingKey {
        case token
        case expiresAt = "expires_at"
    }

    public init(token: String, expiresAt: String) {
        self.token = token
        self.expiresAt = expiresAt
    }
}
