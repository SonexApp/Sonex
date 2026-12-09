import Foundation

/// One entry in a record's history (Nov 21). `user` artifacts are a note
/// and/or photo added by an owner; `system` artifacts are written by the
/// server when the record changes hands (seller → buyer, date, cash).
public struct Artifact: Codable, Identifiable, Equatable {
    public enum Kind: String, Codable { case user, system }

    public let id: String
    public let vinylEntryId: String
    public let kind: Kind
    public let authorId: String?
    public let title: String?
    public let body: String?
    public let imageUrl: String?
    public let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, title, body
        case vinylEntryId = "vinyl_entry_id"
        case authorId = "author_id"
        case imageUrl = "image_url"
        case createdAt = "created_at"
    }

    public var createdDate: Date? { SonexDate.parse(createdAt) }

    /// Only the author can delete a user artifact, and only while they own
    /// the record (the server enforces the same rule).
    public func isDeletable(byOwner viewerId: String?, viewerOwnsRecord: Bool) -> Bool {
        kind == .user && viewerOwnsRecord && authorId != nil && authorId == viewerId
    }
}
