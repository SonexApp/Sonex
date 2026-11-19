//
//  MusicBrainzAPIManager.swift
//  Sonex
//
//  Created by Assistant on 4/12/26.
//

import Foundation

@Observable
class MusicBrainzAPIManager {
    static let shared = MusicBrainzAPIManager()
    
    private let baseURL = "https://musicbrainz.org/ws/2"
    private let userAgent = "Sonex/1.0 (contact@sonexapp.com)"
    
    private init() {}

    /// MusicBrainz allows about one request per second per client; going faster
    /// gets 503s. Searches wait their turn instead of failing.
    private var nextSearchAllowedAt = Date.distantPast
    
    // MARK: - Search Methods

    /// GET a MusicBrainz search endpoint. Query values go through URLComponents,
    /// so user text (e.g. "Simon & Garfunkel") can't break or add URL parameters.
    private func search<T: Decodable>(_ entity: String, query: String, limit: Int) async throws -> T {
        var components = URLComponents(string: "\(baseURL)/\(entity)")
        components?.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        guard let url = components?.url else { throw MusicBrainzError.invalidURL }

        let wait = nextSearchAllowedAt.timeIntervalSinceNow
        nextSearchAllowedAt = max(nextSearchAllowedAt, Date()).addingTimeInterval(1.1)
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        var (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 503 {
            // Rate-limited: back off once, then give up (callers fall back to Apple Music).
            try await Task.sleep(for: .milliseconds(1500))
            (data, response) = try await URLSession.shared.data(for: request)
        }
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw MusicBrainzError.networkError
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Artist-name suggestions (AlbumInfoView autocomplete).
    func searchArtists(query: String) async throws -> [MusicBrainzArtist] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let result: MusicBrainzArtistSearchResult = try await search(
            "artist", query: "artist:(\(RecordSearchQuery.luceneEscaped(trimmed)))", limit: 10)
        return result.artists
    }

    /// One search bar (SNX-19): matches the text as an album, an artist, or
    /// both at once. See `RecordSearchQuery.luceneReleaseQuery` for the clauses.
    func searchReleases(matching query: RecordSearchQuery, limit: Int = 40) async throws -> [MusicBrainzRelease] {
        guard query.isSearchable else { return [] }
        let result: MusicBrainzReleaseSearchResult = try await search(
            "release", query: query.luceneReleaseQuery, limit: limit)
        return result.releases
    }

    /// Exact lookup when both artist and album are already known (AlbumInfoView
    /// fills in year / label / MusicBrainz id for the chosen record).
    func searchReleases(artist: String, title: String) async throws -> [MusicBrainzRelease] {
        let artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !artist.isEmpty, !title.isEmpty else { return [] }
        let lucene = "artist:\"\(RecordSearchQuery.luceneEscaped(artist))\" AND release:\"\(RecordSearchQuery.luceneEscaped(title))\""
        let result: MusicBrainzReleaseSearchResult = try await search("release", query: lucene, limit: 10)
        return result.releases
    }

    /// Album-title suggestions for a known artist (AlbumInfoView autocomplete),
    /// one entry per distinct title.
    func searchAlbumTitles(artist: String, titleQuery: String) async throws -> [MusicBrainzRelease] {
        let artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = titleQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !artist.isEmpty, !title.isEmpty else { return [] }

        let lucene = "artist:\"\(RecordSearchQuery.luceneEscaped(artist))\" AND release:\(RecordSearchQuery.luceneEscaped(title))*"
        let result: MusicBrainzReleaseSearchResult = try await search("release", query: lucene, limit: 8)

        var seenTitles = Set<String>()
        return result.releases.filter { seenTitles.insert($0.title.lowercased()).inserted }
    }
    
    func getReleaseDetails(releaseId: String) async throws -> MusicBrainzReleaseDetail {
        let urlString = "\(baseURL)/release/\(releaseId)?inc=artist-credits+labels+recordings+media&fmt=json"
        
        guard let url = URL(string: urlString) else {
            throw MusicBrainzError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw MusicBrainzError.networkError
        }
        
        return try JSONDecoder().decode(MusicBrainzReleaseDetail.self, from: data)
    }
    
    func getCoverArtURL(releaseId: String) async throws -> String? {
        let urlString = "https://coverartarchive.org/release/\(releaseId)/front"
        
        guard let url = URL(string: urlString) else {
            throw MusicBrainzError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        
        let (_, response) = try await URLSession.shared.data(for: request)
        
        if let httpResponse = response as? HTTPURLResponse,
           httpResponse.statusCode == 200 {
            return urlString
        }
        
        return nil
    }
    
    // MARK: - Release Group Methods
    
    /// Returns the release-group ID for a given release.
    func getReleaseGroupId(releaseId: String) async throws -> String? {
        let urlString = "\(baseURL)/release/\(releaseId)?inc=release-groups&fmt=json"
        
        guard let url = URL(string: urlString) else {
            throw MusicBrainzError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw MusicBrainzError.networkError
        }
        
        let releaseWithGroup = try JSONDecoder().decode(MusicBrainzReleaseWithGroup.self, from: data)
        return releaseWithGroup.releaseGroup?.id
    }
    
    /// Fetches all release IDs that belong to a release group.
    func getReleaseIdsInGroup(releaseGroupId: String) async throws -> [String] {
        let urlString = "\(baseURL)/release?release-group=\(releaseGroupId)&fmt=json&limit=25"
        
        guard let url = URL(string: urlString) else {
            throw MusicBrainzError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw MusicBrainzError.networkError
        }
        
        // The browse endpoint returns a minimal shape — only id/title per release,
        // not the full release object. Use a lightweight stub for decoding.
        let result = try JSONDecoder().decode(MusicBrainzBrowseReleasesResult.self, from: data)
        return result.releases.map(\.id)
    }
    
    /// Resolves the final redirect URL for a Cover Art Archive front image.
    /// Returns `nil` if no artwork exists for that release.
    func resolveCoverArtURL(releaseId: String) async -> String? {
        // Use the CAA JSON API to check existence rather than a HEAD probe.
        // This is more reliable across redirects and rate limiting.
        let urlString = "https://coverartarchive.org/release/\(releaseId)"
        guard let url = URL(string: urlString) else { return nil }

        var request = URLRequest(url: url)
        request.setValue("Sonex/1.0 (contact@sonexapp.com)", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            return nil
        }

        // Parse the images array and return the first front-image URL
        guard let caaResponse = try? JSONDecoder().decode(CoverArtArchiveResponse.self, from: data),
              let frontImage = caaResponse.images.first(where: { $0.front == true }) else {
            return nil
        }

        // Prefer the large thumbnail (500px) for display; fall back to full image
        return frontImage.thumbnails?.large ?? frontImage.thumbnails?.small ?? frontImage.image
    }

    /// Fetches all cover art images for a single release from the CAA JSON API.
    /// Returns every available image URL, not just the front cover.
    func fetchAllCoverArtImages(releaseId: String) async -> [CoverArtImage] {
        let urlString = "https://coverartarchive.org/release/\(releaseId)"
        guard let url = URL(string: urlString) else { return [] }

        var request = URLRequest(url: url)
        request.setValue("Sonex/1.0 (contact@sonexapp.com)", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200,
              let caaResponse = try? JSONDecoder().decode(CoverArtArchiveResponse.self, from: data) else {
            return []
        }

        return caaResponse.images
    }
    
    /// Convenience: given a release ID, fetches the release group, all sibling releases,
    /// and then checks which ones have cover art. Returns up to `limit` art URLs with
    /// their corresponding release IDs.
    func fetchCoverOptions(
        releaseId: String,
        limit: Int = 12
    ) async throws -> [ReleaseCoverOption] {
        // 1. Get the release-group ID
        guard let groupId = try await getReleaseGroupId(releaseId: releaseId) else {
            // Fallback: just try the one release we have
            if let url = await resolveCoverArtURL(releaseId: releaseId) {
                return [ReleaseCoverOption(releaseId: releaseId, coverArtUrl: url)]
            }
            return []
        }
        
        // 2. Get all release IDs in that group
        let allIds = try await getReleaseIdsInGroup(releaseGroupId: groupId)
        
        // 3. Concurrently fetch the CAA image list for each release, capped at `limit`
        //    Collect every unique image URL so the user can pick any pressing variant.
        let idsToCheck = Array(allIds.prefix(limit))

        var options: [ReleaseCoverOption] = []
        var seenURLs = Set<String>()

        await withTaskGroup(of: [ReleaseCoverOption].self) { group in
            for id in idsToCheck {
                group.addTask { [weak self] in
                    guard let self else { return [] }
                    let images = await self.fetchAllCoverArtImages(releaseId: id)
                    // Build one option per unique image URL for this release
                    return images.compactMap { img -> ReleaseCoverOption? in
                        // Prefer large thumbnail, fall back through sizes to raw
                        let url = img.thumbnails?.large
                            ?? img.thumbnails?.small
                            ?? img.image
                        guard !url.isEmpty else { return nil }
                        return ReleaseCoverOption(releaseId: id, coverArtUrl: url)
                    }
                }
            }
            for await releaseOptions in group {
                for option in releaseOptions {
                    // De-duplicate by URL across all releases
                    if seenURLs.insert(option.coverArtUrl).inserted {
                        options.append(option)
                    }
                }
            }
        }

        return options
    }
}

// MARK: - Data Models

struct MusicBrainzArtist: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let disambiguation: String?
    
    var displayName: String {
        if let disambiguation = disambiguation, !disambiguation.isEmpty {
            return "\(name) (\(disambiguation))"
        }
        return name
    }
}

struct MusicBrainzArtistSearchResult: Codable {
    let artists: [MusicBrainzArtist]
}

struct MusicBrainzRelease: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let date: String?
    let country: String?
    let labelInfo: [MusicBrainzLabelInfo]?
    let artistCredit: [MusicBrainzArtistCredit]
    let textRepresentation: MusicBrainzTextRepresentation?
    let barcode: String?
    let releaseGroup: MusicBrainzReleaseGroup?
    let media: [MusicBrainzMedium]?
    
    enum CodingKeys: String, CodingKey {
        case id, title, date, country, barcode, media
        case labelInfo = "label-info"
        case artistCredit = "artist-credit"
        case textRepresentation = "text-representation"
        case releaseGroup = "release-group"
    }
    
    var artistName: String {
        return artistCredit.first?.name ?? "Unknown Artist"
    }
    
    var year: Int? {
        guard let date = date else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        if let fullDate = formatter.date(from: date) {
            return Calendar.current.component(.year, from: fullDate)
        }
        // Try just year format
        if let year = Int(String(date.prefix(4))) {
            return year
        }
        return nil
    }
    
    var labelName: String? {
        return labelInfo?.first?.label?.name
    }
}

struct MusicBrainzReleaseSearchResult: Codable {
    let releases: [MusicBrainzRelease]
}

struct MusicBrainzReleaseDetail: Codable {
    let id: String
    let title: String
    let date: String?
    let country: String?
    let labelInfo: [MusicBrainzLabelInfo]?
    let artistCredit: [MusicBrainzArtistCredit]
    let textRepresentation: MusicBrainzTextRepresentation?
    let barcode: String?
    let media: [MusicBrainzMedia]?
    
    enum CodingKeys: String, CodingKey {
        case id, title, date, country, barcode, media
        case labelInfo = "label-info"
        case artistCredit = "artist-credit"
        case textRepresentation = "text-representation"
    }
}

struct MusicBrainzArtistCredit: Codable, Equatable {
    let name: String
    let artist: MusicBrainzArtist?
}

struct MusicBrainzLabelInfo: Codable, Equatable {
    let label: MusicBrainzLabel?
    let catalogNumber: String?
    
    enum CodingKeys: String, CodingKey {
        case label
        case catalogNumber = "catalog-number"
    }
}

struct MusicBrainzLabel: Codable, Equatable {
    let id: String
    let name: String
}

struct MusicBrainzTextRepresentation: Codable, Equatable {
    let language: String?
    let script: String?
}

struct MusicBrainzMedia: Codable {
    let format: String?
    let trackCount: Int?
    
    enum CodingKeys: String, CodingKey {
        case format
        case trackCount = "track-count"
    }
}

// MARK: - Release Group Models

struct MusicBrainzReleaseGroup: Codable, Equatable {
    let id: String
    let title: String?
    /// "Album", "Single", "EP", … (present in search results)
    let primaryType: String?
    /// e.g. ["Live"], ["Compilation"]
    let secondaryTypes: [String]?

    enum CodingKeys: String, CodingKey {
        case id, title
        case primaryType = "primary-type"
        case secondaryTypes = "secondary-types"
    }
}

/// One medium of a release; only the format is used ("12\" Vinyl", "CD", …).
struct MusicBrainzMedium: Codable, Equatable {
    let format: String?
}

struct MusicBrainzReleaseWithGroup: Codable {
    let id: String
    let title: String
    let releaseGroup: MusicBrainzReleaseGroup?
    
    enum CodingKeys: String, CodingKey {
        case id, title
        case releaseGroup = "release-group"
    }
}

/// A resolved release with a confirmed cover art URL.
/// `id` is synthesised from the releaseId + URL so that multiple images
/// from the same release are each treated as a distinct selectable option.
struct ReleaseCoverOption: Identifiable, Equatable {
    let releaseId: String
    let coverArtUrl: String

    var id: String { "\(releaseId)|\(coverArtUrl)" }
}

// MARK: - MusicBrainz Browse Endpoint Models

/// Lightweight stub for the MB browse endpoint (`/release?release-group=`).
/// The browse response only guarantees `id` and `title` per release —
/// it does NOT include artist-credit or label-info, so we cannot reuse
/// `MusicBrainzRelease` here (its non-optional `artistCredit` would fail decoding).
private struct MusicBrainzBrowseRelease: Codable {
    let id: String
    let title: String
}

private struct MusicBrainzBrowseReleasesResult: Codable {
    let releases: [MusicBrainzBrowseRelease]
}

// MARK: - Cover Art Archive Models

struct CoverArtArchiveResponse: Codable {
    let images: [CoverArtImage]
    let release: String?
}

struct CoverArtImage: Codable {
    let id: CoverArtImageID
    let image: String
    let front: Bool?
    let back: Bool?
    let thumbnails: CoverArtThumbnails?
    let comment: String?
    let approved: Bool?

    enum CodingKeys: String, CodingKey {
        case id, image, front, back, thumbnails, comment, approved
    }
}

/// CAA image IDs can be either a plain integer or a string UUID.
enum CoverArtImageID: Codable, Hashable {
    case integer(Int)
    case string(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int.self) {
            self = .integer(intVal)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .integer(let v): try container.encode(v)
        case .string(let v):  try container.encode(v)
        }
    }
}

struct CoverArtThumbnails: Codable {
    let small: String?
    let large: String?
    let size250: String?
    let size500: String?
    let size1200: String?

    enum CodingKeys: String, CodingKey {
        case small, large
        case size250  = "250"
        case size500  = "500"
        case size1200 = "1200"
    }
}

enum MusicBrainzError: Error, LocalizedError {
    case invalidURL
    case networkError
    case decodingError
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid URL"
        case .networkError:
            return "Network error occurred"
        case .decodingError:
            return "Failed to decode response"
        }
    }
}
