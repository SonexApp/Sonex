//
//  SonexDBManager+SpinTags.swift
//  Sonex
//
//  SNX-85 / SNX-86: tag ids come from the server's registry (`spin_tags`).
//  Linking still sets `vinyl_entries.nfc_tag_hash`; a database trigger refuses
//  ids that aren't in the registry, are linked elsewhere, or were issued to
//  another account.
//

import Foundation
import Supabase
import SonexShared

/// What a tag shows to someone who taps it (`lookup_spin_tag`).
struct SpinTagLookup: Decodable, Sendable {
    let status: String            // linked | unlinked | retired | unknown
    let vinylEntryId: String?
    let title: String?
    let artist: String?

    enum CodingKeys: String, CodingKey {
        case status, title, artist
        case vinylEntryId = "vinyl_entry_id"
    }
}

extension SonexDBManager {

    /// A new tag id for a blank tag (22 base64url characters).
    func issueSpinTag() async throws -> String {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }
        return try await supabase.rpc("issue_spin_tag").execute().value
    }

    func lookupSpinTag(_ tagId: String) async throws -> SpinTagLookup {
        guard isOnline else { throw SonexDBError.noNetworkConnection }
        nonisolated struct Params: Encodable, Sendable { let p_tag_id: String }
        return try await supabase.rpc("lookup_spin_tag", params: Params(p_tag_id: tagId)).execute().value
    }

    /// The tag id to link for what a scan found (SNX-85):
    /// - a tag linked to `vinylId` keeps its id;
    /// - a tag linked to another record is refused;
    /// - a free tag that already holds the https link (pre-encoded) keeps its id;
    /// - a blank, foreign or old-format tag gets a new id from the server.
    func spinTagIdToLink(for contents: SpinTag.Contents, vinylId: String?) async throws -> String {
        if let id = contents.id {
            if let linked = try await checkNFCTagRegistration(tagHash: id) {
                guard linked.id == vinylId else { throw SonexDBError.tagAlreadyLinked }
                return id
            }
            if contents.isCurrentFormat { return id }
        }
        return try await issueSpinTag()
    }
}
