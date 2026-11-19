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

    /// Album vs. single / EP / compilation / live — used to rank studio albums first.
    enum Kind: Equatable { case album, ep, single, compilation, live, unknown }
    let kind: Kind
    /// True when MusicBrainz lists a vinyl medium; nil when unknown (MusicKit).
    let isVinyl: Bool?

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

    /// Searches the Apple Music catalog for albums matching free text — an
    /// album title, an artist, or both ("olivia rodrigo guts"). Apple's own
    /// ranking handles mixed terms; RecordSearchView re-ranks the merged list.
    func searchAlbums(matching query: RecordSearchQuery, limit: Int = 25) async -> [UnifiedSearchResult] {
        guard isAuthorized, query.isSearchable else { return [] }
        do {
            var request = MusicCatalogSearchRequest(term: query.text, types: [Album.self])
            request.limit = limit
            let response = try await request.response()
            return response.albums.map(UnifiedSearchResult.init(from:))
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
            kind: album.isSingle == true ? .single
                : album.isCompilation == true ? .compilation
                : album.title.hasSuffix(" - EP") ? .ep
                : .album,
            isVinyl: nil,
            musicBrainzRelease: nil,
            musicKitAlbumID: album.id
        )
    }
}

// MARK: - MusicBrainzRelease → UnifiedSearchResult

extension UnifiedSearchResult {
    private static func kind(of group: MusicBrainzReleaseGroup?) -> Kind {
        let secondary = group?.secondaryTypes ?? []
        if secondary.contains("Live") { return .live }
        if secondary.contains("Compilation") { return .compilation }
        switch group?.primaryType {
        case "Album": return .album
        case "EP":    return .ep
        case "Single": return .single
        default:      return .unknown
        }
    }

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
            kind: Self.kind(of: release.releaseGroup),
            isVinyl: release.media.map { media in
                media.contains { $0.format?.localizedCaseInsensitiveContains("vinyl") == true }
            },
            musicBrainzRelease: release,
            musicKitAlbumID: nil
        )
    }
}
