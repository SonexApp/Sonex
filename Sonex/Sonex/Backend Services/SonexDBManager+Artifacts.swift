//
//  SonexDBManager+Artifacts.swift
//  Sonex
//
//  Record artifacts (Nov 21): a chronological history of a record, made of
//  the owner's notes / photos and system entries written when the record
//  changes hands. Rules live on the server (migration 20261121000000):
//  only the current owner reads them; only the author deletes their own,
//  and only while they still own the record.
//

import Foundation
import Supabase
import SonexShared
import UIKit

extension SonexDBManager {
    /// Oldest first, so the list reads as the record's story.
    func fetchArtifacts(vinylId: String) async throws -> [Artifact] {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }
        return try await supabase
            .from("artifacts")
            .select("id, vinyl_entry_id, kind, author_id, title, body, image_url, created_at")
            .eq("vinyl_entry_id", value: vinylId)
            .order("created_at", ascending: true)
            .execute()
            .value
    }

    /// Adds a note, a photo, or both. The photo is uploaded first to the
    /// user's own `artifacts/` folder; if saving the row then fails, the file
    /// is removed again.
    func addArtifact(vinylId: String, body: String, image: UIImage?) async throws -> Artifact {
        let note = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty || image != nil else {
            throw SonexDBError.imageProcessingError("Add a message or a photo.")
        }
        guard note.count <= 1000 else {
            throw SonexDBError.imageProcessingError("Keep the message under 1,000 characters.")
        }
        let authorId = try await getCurrentSonexUserId()

        var imageUrl: String?
        if let image {
            imageUrl = try await uploadUserImage(image, folder: "artifacts")
        }

        struct NewArtifact: Encodable {
            let vinyl_entry_id: String
            let author_id: String
            let body: String?
            let image_url: String?
        }
        do {
            return try await supabase
                .from("artifacts")
                .insert(NewArtifact(vinyl_entry_id: vinylId, author_id: authorId,
                                    body: note.isEmpty ? nil : note, image_url: imageUrl))
                .select("id, vinyl_entry_id, kind, author_id, title, body, image_url, created_at")
                .single()
                .execute()
                .value
        } catch {
            if let imageUrl { try? await deleteCoverArtFromStorage(url: imageUrl) }
            throw error
        }
    }

    /// Deletes one of the user's own artifacts (and its photo).
    func deleteArtifact(_ artifact: Artifact) async throws {
        guard isOnline else { throw SonexDBError.noNetworkConnection }
        struct Row: Decodable { let id: String }
        let rows: [Row] = try await supabase
            .from("artifacts")
            .delete()
            .eq("id", value: artifact.id)
            .select("id")
            .execute()
            .value
        guard !rows.isEmpty else { throw SonexDBError.notOwner }
        if let url = artifact.imageUrl { try? await deleteCoverArtFromStorage(url: url) }
    }
}

// MARK: - Image upload

extension SonexDBManager {
    /// Uploads a JPEG to `album-covers/<auth uid>/<folder>/<uuid>.jpg` (the
    /// user's own Storage folder) and returns its public URL. Large photos
    /// are scaled down to `maxDimension` first.
    func uploadUserImage(_ image: UIImage, folder: String, maxDimension: CGFloat = 1600) async throws -> String {
        guard let authId = userID?.lowercased() else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }
        guard let data = image.scaledToFit(maxDimension).jpegData(compressionQuality: 0.8) else {
            throw SonexDBError.imageProcessingError("Failed to convert image to JPEG")
        }
        let path = "\(authId)/\(folder)/\(UUID().uuidString.lowercased()).jpg"
        try await supabase.storage
            .from("album-covers")
            .upload(path, data: data, options: FileOptions(cacheControl: "3600", contentType: "image/jpeg", upsert: false))
        return try supabase.storage.from("album-covers").getPublicURL(path: path).absoluteString
    }
}

extension UIImage {
    /// This image scaled down so its longest side is at most `maxDimension`.
    func scaledToFit(_ maxDimension: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return self }
        let scale = maxDimension / longest
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

// MARK: - Profile photo (SNX-71)

extension SonexDBManager {
    /// Uploads a (cropped) profile photo, points `users.avatar_url` at it and
    /// removes the previous photo. Returns the new URL.
    @discardableResult
    func setAvatar(_ image: UIImage, replacing previousUrl: String?) async throws -> String {
        let url = try await uploadUserImage(image, folder: "avatar", maxDimension: 600)
        do {
            try await updateProfile(ProfileUpdatePayload(avatarUrl: url))
        } catch {
            try? await deleteCoverArtFromStorage(url: url)
            throw error
        }
        if let previousUrl { try? await deleteCoverArtFromStorage(url: previousUrl) }
        return url
    }

    /// Back to the color + initials avatar.
    func removeAvatar(currentUrl: String?) async throws {
        try await updateProfile(ProfileUpdatePayload(clearedFields: [.avatarUrl]))
        if let currentUrl { try? await deleteCoverArtFromStorage(url: currentUrl) }
    }
}
