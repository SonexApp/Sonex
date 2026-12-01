// MARK: DiscoverPostType
import SwiftUI

public enum DiscoverPostType: String, Codable, CaseIterable, Equatable {
    case crateDrop      = "crate_drop"
    case recordSwap     = "record_swap"
    case collectionSale = "collection_sale"
    case scouting       = "scouting"
    case djSet          = "dj_set"
    case recordStore    = "record_store"
    case dancingBar     = "dancing_bar"
    /// Shown as "Listening Space". The stored value stays `listening_bar`
    /// so existing posts don't need migrating.
    case listeningSpace = "listening_bar"
    case event          = "event"
}

// MARK: - Presentation (single source for the whole app)

extension DiscoverPostType {
    public var displayName: String {
        switch self {
        case .crateDrop:      return "Crate Drop"
        case .recordSwap:     return "Record Swap"
        case .collectionSale: return "Collection Sale"
        case .scouting:       return "Scouting"
        case .djSet:          return "DJ Set"
        case .recordStore:    return "Record Store"
        case .dancingBar:     return "Dancing Bar"
        case .listeningSpace: return "Listening Space"
        case .event:          return "Special Event"
        }
    }

    public var color: Color {
        switch self {
        // Retro theme (Nov 20): see RetroPalette.
        case .crateDrop:      return RetroPalette.mustard
        case .recordSwap:     return RetroPalette.spicy
        case .collectionSale: return RetroPalette.olive
        case .scouting:       return RetroPalette.teal
        case .djSet:          return RetroPalette.berry
        case .recordStore:    return RetroPalette.dustyBlue
        case .listeningSpace: return RetroPalette.plum
        case .dancingBar:     return RetroPalette.jade
        case .event:          return RetroPalette.ember
        }
    }

    /// SF Symbol for map markers, lists and headers.
    public var icon: String {
        switch self {
        case .crateDrop:      return "archivebox.fill"
        case .recordSwap:     return "arrow.triangle.swap"
        case .collectionSale: return "tag.fill"
        case .scouting:       return "magnifyingglass"
        case .djSet:          return "music.mic"
        case .recordStore:    return "storefront"
        case .dancingBar:     return "figure.socialdance"
        case .listeningSpace: return "hifispeaker.2"
        case .event:          return "calendar"
        }
    }

    public var description: String {
        switch self {
        case .crateDrop:      return "Records dropped at a location for discovery"
        case .recordSwap:     return "Bring some, swap some - meetup focused event"
        case .collectionSale: return "User downsizing their collection with Spin Tags"
        case .scouting:       return "Searching for specific albums from wishlist"
        case .djSet:          return "DJ performance or set"
        case .recordStore:    return "Record store location"
        case .dancingBar:     return "Venue for live music performances"
        case .listeningSpace: return "Space for listening to vinyl records"
        case .event:          return "Listening party, release, signing or pop-up (Signature)"
        }
    }

    /// Permanent vinyl businesses curated by Sonex (record stores, listening
    /// spaces, dancing bars): they never expire, show no author, and can be
    /// reported as permanently closed.
    public var isPermanentVenue: Bool {
        switch self {
        case .recordStore, .dancingBar, .listeningSpace: return true
        default: return false
        }
    }
}
