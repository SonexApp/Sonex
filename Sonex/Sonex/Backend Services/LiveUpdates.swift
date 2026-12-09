//
//  LiveUpdates.swift
//  Sonex
//
//  OPS-01: one Realtime channel per signed-in session for everything about
//  the user's exchanges, messages and follows.
//
//  The server broadcasts a small ids-only event to the private topic
//  `user:<users.id>` whenever a row involving the user changes (migration
//  20261120000000). Only that user can join the topic (RLS on
//  realtime.messages), and screens re-fetch through the normal RLS-protected
//  queries, so nothing private travels in the event.
//
//  This replaced six Postgres Changes channels that each view opened and
//  closed. Every join of those created a server-side subscription row, and the
//  server polled the database log while any were open: that churn used up the
//  project's disk IO budget.
//
//  Screens listen with `.onReceive(NotificationCenter.default.publisher(for: .liveUserChange))`.
//

import SwiftUI
import Supabase

/// One server event: which table changed, and the ids needed to react.
struct LiveChange: Sendable {
    enum Table: String, Sendable { case exchanges, messages, friendships }

    let table: Table
    let op: String
    let exchangeId: String?
    let requesterId: String?
    let addresseeId: String?

    init?(_ message: JSONObject) {
        // realtime.send events arrive as {event, payload: {...}, type}.
        guard let payload = message["payload"]?.objectValue,
              let table = payload["table"]?.stringValue.flatMap(Table.init(rawValue:)) else { return nil }
        self.table = table
        op = payload["op"]?.stringValue ?? ""
        exchangeId = payload["exchange_id"]?.stringValue
        requesterId = payload["requester_id"]?.stringValue
        addresseeId = payload["addressee_id"]?.stringValue
    }
}

extension Notification.Name {
    /// Posted on the main thread with a `LiveChange` as the object.
    static let liveUserChange = Notification.Name("liveUserChange")
    /// Your own Discover post was deleted; object is its id.
    static let discoverPostRemoved = Notification.Name("discoverPostRemoved")
}

@MainActor
final class LiveUpdates {
    static let shared = LiveUpdates()

    private let db = SonexDBManager.shared
    private var channel: RealtimeChannelV2?
    private var listener: Task<Void, Never>?
    private var starting = false

    private init() {}

    /// Joins `user:<id>` once. Safe to call repeatedly (sign-in, foreground).
    func start() async {
        guard channel == nil, !starting, db.isAuthenticated else { return }
        starting = true
        defer { starting = false }
        guard let userId = try? await db.getCurrentSonexUserId() else { return }

        let channel = db.supabase.channel("user:\(userId)") { $0.isPrivate = true }
        let events = channel.broadcastStream(event: "changed")
        do {
            try await channel.subscribeWithError()
        } catch {
            // Live updates are an enhancement: screens still reload on appear,
            // on foreground and on push taps (BUG-29).
            print("⚠️ [LiveUpdates] Couldn't join user channel: \(error)")
            await db.supabase.removeChannel(channel)
            return
        }
        self.channel = channel
        listener = Task {
            for await message in events {
                guard let change = LiveChange(message) else { continue }
                NotificationCenter.default.post(name: .liveUserChange, object: change)
            }
        }
    }

    /// Leaves the channel (background, sign-out).
    func stop() async {
        listener?.cancel()
        listener = nil
        if let channel {
            self.channel = nil
            await db.supabase.removeChannel(channel)
        }
    }

    /// Leave while in the background, rejoin when the app is active again.
    func handle(_ phase: ScenePhase) {
        switch phase {
        case .active: Task { await start() }
        case .background: Task { await stop() }
        default: break
        }
    }
}
