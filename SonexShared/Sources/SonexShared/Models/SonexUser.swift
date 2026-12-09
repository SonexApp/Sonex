import Foundation

/// Profile kind chosen at Create Profile (SNX-95).
public enum AccountType: String, Codable, CaseIterable {
    case collector, business
    public var displayName: String { self == .collector ? "Collector" : "Business" }
}

public struct SonexUser: Codable, Identifiable {
    public let id: String
    public let userId: String
    public var username: String
    public var displayName: String?
    public var avatarUrl: String?
    public var bio: String?
    public var neighborhood: String?
    public var isSignature: Bool
    public let createdAt: String?
    /// Version of the Terms + Privacy Policy last accepted (SNX-28); set by the server.
    public var termsVersion: String?
    /// "collector" (default) or "business" (SNX-95). Optional so older cached
    /// profiles still decode; use `isBusiness`.
    public var accountType: String?
    /// Server-set only (SNX-105); never sent by the app.
    public var isAdmin: Bool?

    public var isBusiness: Bool { accountType == AccountType.business.rawValue }
    public var isAdminUser: Bool { isAdmin == true }
    
    public init(
        id: String,
        userId: String,
        username: String,
        displayName: String? = nil,
        avatarUrl: String? = nil,
        bio: String? = nil,
        neighborhood: String? = nil,
        isSignature: Bool = false,
        createdAt: String? = nil
    ) {
        self.id = id
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.bio = bio
        self.neighborhood = neighborhood
        self.isSignature = isSignature
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, username, bio, neighborhood
        case userId = "user_id"
        case displayName = "display_name"
        case avatarUrl   = "avatar_url"
        case isSignature = "is_signature"
        case createdAt   = "created_at"
        case termsVersion = "terms_version"
        case accountType = "account_type"
        case isAdmin = "is_admin"
    }
}
//
//public struct SonexLocation: Codable {
//    public var latitude: Double
//    public var longitude: Double
//    
//    public init(latitude: Double, longitude: Double) {
//        self.latitude = latitude
//        self.longitude = longitude
//    }
//}
