//
//  UnreadExchanges.swift
//  Sonex
//
//  SNX-69: unread chat messages and offer updates per open exchange.
//  "Unread" = messages from the other person (offer changes are system
//  messages from them) since you last had the exchange open. The server keeps
//  your read time (`exchange_reads`) and counts (`my_unread_exchange_counts`).
//
//  Shown as a dot + count on Active Exchange rows, a dot on the Exchange tab,
//  and the app icon badge.
//

import SwiftUI
import UserNotifications
import Supabase

@MainActor
@Observable
final class UnreadExchanges {
    static let shared = UnreadExchanges()

    /// exchange id → unread count (only exchanges with unread items).
    private(set) var counts: [String: Int] = [:]
    var total: Int { counts.values.reduce(0, +) }

    /// The exchange on screen right now; its messages count as read.
    var openExchangeId: String?

    private let db = SonexDBManager.shared
    private var pendingRefresh: Task<Void, Never>?

    private init() {}

    func count(for exchangeId: String) -> Int { counts[exchangeId.lowercased()] ?? 0 }

    /// Re-reads the counts (coalesces bursts, e.g. an offer + its message).
    func refresh() {
        pendingRefresh?.cancel()
        pendingRefresh = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await load()
        }
    }

    func load() async {
        guard db.isAuthenticated, db.isOnline else { return }
        struct Row: Decodable { let exchange_id: String; let unread: Int }
        do {
            let rows: [Row] = try await db.supabase.rpc("my_unread_exchange_counts").execute().value
            var next = Dictionary(uniqueKeysWithValues: rows.map { ($0.exchange_id.lowercased(), $0.unread) })
            if let open = openExchangeId?.lowercased() { next[open] = nil }
            counts = next
            try? await UNUserNotificationCenter.current().setBadgeCount(total)
        } catch {
            print("⚠️ [UnreadExchanges] \(error)")
        }
    }

    /// Opening an exchange (or a message arriving while it's open) reads it.
    func markRead(_ exchangeId: String) async {
        counts[exchangeId.lowercased()] = nil
        try? await UNUserNotificationCenter.current().setBadgeCount(total)
        guard db.isOnline else { return }
        do {
            try await db.supabase.rpc("mark_exchange_read", params: ["p_exchange_id": exchangeId]).execute()
        } catch {
            print("⚠️ [UnreadExchanges] mark read: \(error)")
        }
    }

    func reset() {
        counts = [:]
        openExchangeId = nil
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(0) }
    }
}

/// Amber dot with a count, for list rows.
struct UnreadBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.sonexMilk)
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 20)
                .background(Color.sonexSecondary, in: Capsule())
                .accessibilityLabel("\(count) unread")
        }
    }
}
