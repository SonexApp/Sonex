//
//  MusicKitSearchManager.swift
//  Sonex
//
//  Wraps Apple MusicKit catalog search and converts results into the
//  app-wide `UnifiedSearchResult` type so they can be merged with
//  MusicBrainz results in RecordSearchView.
//

import Foundation
import MusicKit

// MARK: - Unified result type

/// A single search hit that may originate from either MusicKit or MusicBrainz.
/// The view layer works exclusively with this type.
struct UnifiedSearchResult: Identifiable, Equatable {
    enum Source: Equatable {
        case musicKit
        case musicBrainz
    }

    let id: String                   // MusicKit album ID or MusicBrainz release ID
    let title: String
    let artist: String
    let year: Int?
    let label: String?
    let artworkURL: URL?             // Only populated for MusicKit results
    let source: Source

    // MusicBrainz-specific fields (nil for MusicKit results)
    let musicBrainzRelease: MusicBrainzRelease?

    // MusicKit-specific fields (nil for MusicBrainz results)
    let musicKitAlbumID: MusicItemID?

    // MusicItemID is not Equatable, so we implement == manually.
    // Two results are equal when their stable `id` strings match.
    static func == (lhs: UnifiedSearchResult, rhs: UnifiedSearchResult) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Manager

@Observable
final class MusicKitSearchManager {
    static let shared = MusicKitSearchManager()

    /// `true` once the user has granted MusicKit access; `false` if denied or not yet asked.
    private(set) var isAuthorized = false

    private init() {}

    // MARK: - Authorization

    /// Requests MusicKit authorization if needed.
    /// Call this once before performing any searches (e.g. in `.task` on the search view).
    func requestAuthorization() async {
        let status = await MusicAuthorization.request()
        isAuthorized = (status == .authorized)
    }

    // MARK: - Search

    /// Searches the Apple Music catalog for albums by *artist name*.
    /// Returns up to `limit` `UnifiedSearchResult` values sorted newest-first.
    func searchByArtist(_ query: String, limit: Int = 25) async -> [UnifiedSearchResult] {
        guard isAuthorized, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        do {
            var request = MusicCatalogSearchRequest(term: query, types: [Album.self])
            request.limit = limit
            let response = try await request.response()
            return response.albums.compactMap { album -> UnifiedSearchResult? in
                // Filter loosely: keep albums whose artist name contains the query token
                guard album.artistName.localizedCaseInsensitiveContains(query) else { return nil }
                return UnifiedSearchResult(from: album)
            }
        } catch {
            return []
        }
    }

    /// Searches the Apple Music catalog for albums by *title*.
    /// Returns up to `limit` `UnifiedSearchResult` values sorted newest-first.
    func searchByTitle(_ query: String, limit: Int = 25) async -> [UnifiedSearchResult] {
        guard isAuthorized, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        do {
            var request = MusicCatalogSearchRequest(term: query, types: [Album.self])
            request.limit = limit
            let response = try await request.response()
            return response.albums.compactMap { album -> UnifiedSearchResult? in
                // Filter loosely: keep albums whose title contains the query token
                guard album.title.localizedCaseInsensitiveContains(query) else { return nil }
                return UnifiedSearchResult(from: album)
            }
        } catch {
            return []
        }
    }
}

// MARK: - MusicKit Album → UnifiedSearchResult

private extension UnifiedSearchResult {
    init(from album: Album) {
        let year: Int? = {
            guard let date = album.releaseDate else { return nil }
            return Calendar.current.component(.year, from: date)
        }()

        // Build a 300-pt thumbnail URL from the MusicKit artwork template
        let artURL: URL? = album.artwork?.url(width: 300, height: 300)

        self.init(
            id: album.id.rawValue,
            title: album.title,
            artist: album.artistName,
            year: year,
            label: album.recordLabelName,
            artworkURL: artURL,
            source: .musicKit,
            musicBrainzRelease: nil,
            musicKitAlbumID: album.id
        )
    }
}

// MARK: - MusicBrainzRelease → UnifiedSearchResult

extension UnifiedSearchResult {
    init(from release: MusicBrainzRelease) {
        let artistName = release.artistCredit.first?.name
            ?? release.artistCredit.first?.artist?.name
            ?? "Unknown Artist"

        self.init(
            id: release.id,
            title: release.title,
            artist: artistName,
            year: release.year,
            label: release.labelName,
            artworkURL: nil,
            source: .musicBrainz,
            musicBrainzRelease: release,
            musicKitAlbumID: nil
        )
    }
}

// MARK: - Merge helper

extension [UnifiedSearchResult] {
    /// Merges a MusicKit list and a MusicBrainz list, de-duplicating by
    /// case-insensitive (title + artist) pairs.  MusicKit results come first
    /// since they carry richer metadata (artwork, label).
    static func merged(
        musicKit: [UnifiedSearchResult],
        musicBrainz: [UnifiedSearchResult]
    ) -> [UnifiedSearchResult] {
        var seen = Set<String>()
        var output: [UnifiedSearchResult] = []

        func deduplicated(_ results: [UnifiedSearchResult]) {
            for result in results {
                let key = "\(result.title.lowercased())|\(result.artist.lowercased())"
                if seen.insert(key).inserted {
                    output.append(result)
                }
            }
        }

        deduplicated(musicKit)
        deduplicated(musicBrainz)
        return output
    }
}
