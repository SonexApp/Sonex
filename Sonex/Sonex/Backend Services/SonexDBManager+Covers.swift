//
//  SonexDBManager+Covers.swift
//  Sonex
//
//  Front and back cover photos for a record (SNX-102). Both are uploaded to
//  the user's own folder in the `album-covers` bucket (re-encoded as JPEG,
//  so no photo location metadata), saved on the record, and the previous
//  upload is removed only after the new one is saved (BUG-34).
//

import UIKit
import Supabase
import SonexShared

extension SonexDBManager {

    /// Uploads a new front cover, points the record at it and removes the old
    /// upload. Returns the new URL.
    func replaceFrontCover(_ image: UIImage, for entry: VinylEntry) async throws -> String {
        let registration = VinylRegistrationData()
        registration.title = entry.title
        registration.artist = entry.artist
        let url = try await uploadAndSetCoverArt(for: registration, image: image)
        do {
            try await updateVinylCoverArt(entryId: entry.id, coverArtUrl: url)
        } catch {
            try? await deleteCoverArtFromStorage(url: url)
            throw error
        }
        await removeReplacedUpload(entry.coverArtUrl, newUrl: url)
        await clearAllVinylEntriesCache()
        notifyCollectionChanged()
        return url
    }

    /// Uploads a back cover photo, saves it on the record and removes the
    /// previous back cover. Returns the new URL.
    @discardableResult
    func setBackCover(_ image: UIImage, for entry: VinylEntry) async throws -> String {
        let url = try await uploadUserImage(image, folder: "back-covers")
        do {
            try await updateBackCover(entryId: entry.id, backCoverUrl: url)
        } catch {
            try? await deleteCoverArtFromStorage(url: url)
            throw error
        }
        await removeReplacedUpload(entry.backCoverUrl, newUrl: url)
        return url
    }

    /// Clears the record's back cover and removes the photo.
    func removeBackCover(for entry: VinylEntry) async throws {
        try await updateBackCover(entryId: entry.id, backCoverUrl: nil)
        await removeReplacedUpload(entry.backCoverUrl, newUrl: nil)
    }

    /// Writes `vinyl_entries.back_cover_url` on one of the user's own records
    /// (nil clears it). The server only accepts URLs in our own bucket.
    /// Throws when no row changed, so a blocked update isn't silent.
    func updateBackCover(entryId: String, backCoverUrl: String?) async throws {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }

        struct BackCoverPatch: Encodable {
            let back_cover_url: String?
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(back_cover_url, forKey: .back_cover_url)   // sends null to clear
            }
            enum CodingKeys: String, CodingKey { case back_cover_url }
        }
        struct Row: Decodable { let id: String }

        let rows: [Row] = try await supabase
            .from("vinyl_entries")
            .update(BackCoverPatch(back_cover_url: backCoverUrl))
            .eq("id", value: entryId)
            .eq("owner_id", value: try await getCurrentSonexUserId())
            .select("id")
            .execute()
            .value
        guard !rows.isEmpty else { throw SonexDBError.notOwner }
        await clearAllVinylEntriesCache()
        notifyCollectionChanged()
    }

    /// Deletes a replaced photo when it's one of our own uploads. A failure
    /// only leaves an orphaned file; the record is already correct.
    private func removeReplacedUpload(_ oldUrl: String?, newUrl: String?) async {
        guard let oldUrl, !oldUrl.isEmpty, oldUrl != newUrl,
              oldUrl.contains("/storage/v1/object/public/album-covers/") else { return }
        try? await deleteCoverArtFromStorage(url: oldUrl)
    }
}
