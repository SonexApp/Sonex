//
//  DataChangeEvents.swift
//  Sonex
//
//  One place that announces data changes (SNX-17 / BUG-13, SNX-18 / BUG-14).
//
//  SonexDBManager posts these after every mutation — follow / unfollow,
//  crate create / delete, record delete, completed exchange — so views never
//  have to remember to post them. Views only listen.
//

import Foundation
import Supabase

extension Notification.Name {
    /// The signed-in user's own stats (crates, exchanges, following, followers) changed.
    static let userStatsDidChange = Notification.Name("UserStatsDidChange")
    /// Who the signed-in user follows (or who follows them) changed.
    static let followingListDidChange = Notification.Name("FollowingListDidChange")
    /// Another user's stats changed. `object` is `["userId": String]`.
    static let viewedUserStatsDidChange = Notification.Name("ViewedUserStatsDidChange")
    /// Records were added to / removed from the signed-in user's crates.
    /// `object` is `["vinylId": String]` when a single record changed.
    static let collectionDidChange = Notification.Name("CollectionDidChange")
}

extension SonexDBManager {

    /// Announces that profile stats changed.
    /// - Parameters:
    ///   - followGraphChanged: also refresh following / follower lists.
    ///   - otherUserId: another user whose stats changed (e.g. the person you followed).
    func notifyProfileStatsChanged(followGraphChanged: Bool = false, otherUserId: String? = nil) {
        Task { @MainActor in
            let center = NotificationCenter.default
            center.post(name: .userStatsDidChange, object: nil)
            if followGraphChanged {
                center.post(name: .followingListDidChange, object: nil)
            }
            if let otherUserId {
                center.post(name: .viewedUserStatsDidChange, object: ["userId": otherUserId])
            }
        }
    }

    /// Announces that the user's collection changed (and with it, crate and
    /// record counts on the profile).
    func notifyCollectionChanged(vinylId: String? = nil) {
        Task { @MainActor in
            NotificationCenter.default.post(name: .collectionDidChange,
                                            object: vinylId.map { ["vinylId": $0] })
            NotificationCenter.default.post(name: .userStatsDidChange, object: nil)
        }
    }

    /// Returns an unsubscribed Realtime channel for follow rows addressed to the
    /// signed-in user (someone followed you). The caller subscribes / unsubscribes.
    func myFollowersChannel() -> RealtimeChannelV2 {
        supabase.channel("my-followers")
    }
}
