import Foundation
// MARK: - Discover Post

public struct DiscoverPost: Codable, Identifiable, Equatable {
    public let id: String
    public let authorId: String?
    public var type: DiscoverPostType
    public var title: String?
    public var description: String?
    public var location: SonexLocation?
    public var address: String?
    public var metadata: [String: AnyCodable]?
    public var active: Bool
    /// When the post stops showing (crate drop / scouting: its lifetime;
    /// events: when the event ends).
    public var expiresAt: String?
    /// Events only: when it starts (nil for other types).
    public var startsAt: String?
    public let createdAt: String?
    public let latitude: Double?
    public let longitude: Double?
    public let crateId: String?
    public let recordId: String?
    /// Exact location of a crate drop / scouting post / collection sale. The
    /// server returns it only to the author (and, for a collection sale, once
    /// it starts); everyone else gets nil and a pin rounded to ~110 m (SNX-27).
    public let privateLocation: PrivateLocation?

    public struct PrivateLocation: Codable, Equatable {
        public let address: String?
        public let latitude: Double?
        public let longitude: Double?
    }

    /// PostgREST select that embeds `privateLocation` (RLS decides who gets it).
    public static let selectWithLocation = "*, discover_post_locations(address, latitude, longitude)"

    enum CodingKeys: String, CodingKey {
        case id, type, title, description, location, address, metadata, active, latitude, longitude
        case privateLocation = "discover_post_locations"
        case authorId  = "author_id"
        case expiresAt = "expires_at"
        case startsAt  = "starts_at"
        case createdAt = "created_at"
        case crateId = "crate_id"
        case recordId = "record_id"
    }
}



// MARK: - Location the viewer may see

extension DiscoverPost {
    /// The address to show: the public one, or the exact one when the server
    /// shared it with this viewer.
    public var visibleAddress: String? { address ?? privateLocation?.address }

    /// The most precise coordinate this viewer may see.
    public var visibleLatitude: Double? { privateLocation?.latitude ?? latitude }
    public var visibleLongitude: Double? { privateLocation?.longitude ?? longitude }
}

// MARK: - Timing

extension DiscoverPost {
    private static func parseDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    public var startDate: Date? { Self.parseDate(startsAt) }
    public var endDate: Date? { Self.parseDate(expiresAt) }

    /// Past its end time (posts without one never expire).
    public func isExpired(at now: Date = Date()) -> Bool {
        guard let end = endDate else { return false }
        return end <= now
    }
}

// MARK: - Venue details

extension DiscoverPost {
    /// The venue's website from `metadata["website"]`, if one is stored.
    /// Only http(s) links are returned, so a bad value can't open another
    /// scheme (e.g. `javascript:` or a deep link into another app).
    public var websiteURL: URL? {
        guard let raw = metadata?["website"]?.value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: withScheme),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else { return nil }
        return url
    }
}
