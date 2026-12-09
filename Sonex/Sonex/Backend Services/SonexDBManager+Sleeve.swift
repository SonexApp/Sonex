//
//  SonexDBManager+Sleeve.swift
//  Sonex
//
//  SNX-100: records without a cover get a generated sleeve, uploaded like a
//  custom cover photo (`album-covers/<auth id>/covers/…`) and saved as the
//  record's `cover_art_url`.
//

import Foundation
import Supabase
import SonexShared

extension SonexDBManager {
    /// Records whose sleeve is being made right now, so two screens opening
    /// the same coverless record don't upload two sleeves.
    private static var sleevesInFlight: Set<String> = []

    /// Generates, uploads and saves a sleeve for `entry` when it has no cover.
    /// Returns nil (and does nothing) when the record already has a cover,
    /// isn't the signed-in user's, the phone is offline, or anything fails;
    /// a later visit tries again. Posts `collectionDidChange` on success.
    func generateSleeveIfMissing(for entry: VinylEntry) async -> String? {
        guard entry.coverArtUrl?.isEmpty ?? true,
              isOnline,
              let authFolder = userID?.lowercased() else { return nil }
        // The server also enforces ownership (Storage folder policy and the
        // owner_id filter on the update); this only avoids wasted work.
        guard let myId = try? await getCurrentSonexUserId(), myId == entry.ownerId else { return nil }

        guard Self.sleevesInFlight.insert(entry.id).inserted else { return nil }
        defer { Self.sleevesInFlight.remove(entry.id) }

        guard let data = GeneratedSleeve.jpegData(title: entry.title, artist: entry.artist, recordId: entry.id) else {
            return nil
        }
        let path = "\(authFolder)/covers/\(GeneratedSleeve.fileName(forRecord: entry.id))"
        let bucket = supabase.storage.from("album-covers")
        do {
            try await bucket.upload(path, data: data,
                                    options: FileOptions(cacheControl: "3600", contentType: "image/jpeg", upsert: true))
        } catch {
            print("⚠️ [generateSleeveIfMissing] Upload failed: \(error.localizedDescription)")
            return nil
        }
        do {
            let url = try bucket.getPublicURL(path: path).absoluteString
            try await updateVinylCoverArt(entryId: entry.id, coverArtUrl: url)
            notifyCollectionChanged(vinylId: entry.id)
            return url
        } catch {
            print("⚠️ [generateSleeveIfMissing] Save failed: \(error.localizedDescription)")
            _ = try? await bucket.remove(paths: [path]) // don't leave an unused file
            return nil
        }
    }
}
