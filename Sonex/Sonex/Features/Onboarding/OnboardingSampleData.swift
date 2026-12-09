//
//  OnboardingSampleData.swift
//  Sonex
//
//  SNX-96: made-up records, crates, posts and exchanges for the tab tours'
//  mock screens. Local constants only: never written to the database or to
//  any cache, and never mixed with the user's own data.
//

import SwiftUI
import SonexShared

enum OnboardingSampleData {

    struct Record: Identifiable {
        let title: String
        let artist: String
        let color: Color
        var id: String { title }
    }

    struct Crate: Identifiable {
        let name: String
        let count: Int
        var id: String { name }
    }

    struct Post: Identifiable {
        let type: DiscoverPostType
        let title: String
        let detail: String
        let author: SonexUser?
        var id: String { title }
    }

    struct Exchange: Identifiable {
        let record: Record
        let counterpart: SonexUser
        let summary: String
        let status: String
        let statusTint: Color
        var id: String { summary }
    }

    // MARK: People

    static let me = SonexUser(id: "sample-me", userId: "sample-me", username: "you", displayName: "Your Name",
                              bio: "Soul, jazz and whatever's in the dollar bin.", isSignature: true)
    static let sam = SonexUser(id: "sample-sam", userId: "sample-sam", username: "samspins", displayName: "Sam")
    static let rio = SonexUser(id: "sample-rio", userId: "sample-rio", username: "riodigs", displayName: "Rio")

    // MARK: Records

    static let records: [Record] = [
        Record(title: "Blue Hours", artist: "The Night Shift", color: .sonexInfo),
        Record(title: "Sunflower Funk", artist: "Marigold Band", color: .sonexWarning),
        Record(title: "Low Tide", artist: "Harbor Lights", color: .sonexOlive),
        Record(title: "Red Room", artist: "Velvet Static", color: .sonexSpicy),
        Record(title: "Neon Garden", artist: "Static Bloom", color: .sonexNeon),
    ]

    // MARK: Crates

    static let crates: [Crate] = [
        Crate(name: "Unsorted", count: 12),
        Crate(name: "Late Night Jazz", count: 8),
        Crate(name: "Funk 45s", count: 23),
    ]
    static let forSale = Crate(name: "For Sale", count: 4)
    static let wishlist = Crate(name: "Wishlist", count: 6)

    // MARK: Discover

    static let posts: [Post] = [
        Post(type: .crateDrop, title: "Free crate on Elm St", detail: "0.3 mi · ends in 3 h", author: sam),
        Post(type: .recordSwap, title: "Sunday swap meet", detail: "0.8 mi · Sun 2 PM", author: rio),
    ]

    /// Pins on the mock map: type and position (fractions of the map).
    static let mapPins: [(DiscoverPostType, CGPoint)] = [
        (.crateDrop, CGPoint(x: 0.25, y: 0.3)),
        (.recordStore, CGPoint(x: 0.7, y: 0.22)),
        (.recordSwap, CGPoint(x: 0.58, y: 0.62)),
        (.djSet, CGPoint(x: 0.2, y: 0.72)),
        (.listeningSpace, CGPoint(x: 0.85, y: 0.75)),
    ]

    static let radiusChips = ["0.5 mi", "1 mi", "3 mi"]

    // MARK: Exchanges

    static let offer = Exchange(record: records[1], counterpart: sam, summary: "@samspins offered $25",
                                status: "Your turn", statusTint: .sonexAccent)
    static let counter = Exchange(record: records[0], counterpart: rio, summary: "You countered at $30",
                                  status: "Their turn", statusTint: .sonexMilk.opacity(0.7))
    static let completed = Exchange(record: records[3], counterpart: sam, summary: "Swapped with @samspins",
                                    status: "Complete", statusTint: .sonexNeon)
}
