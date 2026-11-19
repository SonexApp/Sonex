//
//  RecordSearchQuery.swift
//  Sonex
//
//  SNX-19 / BUG-15 — one search bar for album, artist, or both.
//
//  `RecordSearchQuery` parses whatever the user typed once, and is shared by:
//    • MusicBrainzAPIManager — builds a Lucene query that matches the text as
//      an album, as an artist, or split across both.
//    • RecordSearchView — ranks merged MusicKit + MusicBrainz results by how
//      well they match, and splits "Artist - Title" for manual entry.
//

import Foundation

nonisolated struct RecordSearchQuery: Equatable, Sendable {
    /// The trimmed text as typed.
    let text: String
    /// Lower-cased, accent-folded words with punctuation removed.
    let tokens: [String]
    /// Set when the user separated the parts explicitly:
    /// "Artist - Title" or "Title by Artist".
    let explicitArtist: String?
    let explicitTitle: String?

    init(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = trimmed
        tokens = Self.normalizedTokens(trimmed)

        if let range = trimmed.range(of: " - ") {
            explicitArtist = Self.nonEmpty(String(trimmed[..<range.lowerBound]))
            explicitTitle = Self.nonEmpty(String(trimmed[range.upperBound...]))
        } else if let range = trimmed.range(of: " by ", options: [.caseInsensitive, .backwards]) {
            explicitTitle = Self.nonEmpty(String(trimmed[..<range.lowerBound]))
            explicitArtist = Self.nonEmpty(String(trimmed[range.upperBound...]))
        } else {
            explicitArtist = nil
            explicitTitle = nil
        }
    }

    /// Searching starts at two characters.
    var isSearchable: Bool { text.count >= 2 }

    // MARK: - Normalization

    /// "Beyoncé — Lemonade (Deluxe)" → ["beyonce", "lemonade", "deluxe"].
    /// "&" counts as "and" so "Simon & Garfunkel" matches "simon and garfunkel".
    static func normalizedTokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: "&", with: " and ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    static func normalized(_ text: String) -> String {
        normalizedTokens(text).joined(separator: " ")
    }

    private static func nonEmpty(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    // MARK: - MusicBrainz (Lucene)

    /// A Lucene query for MusicBrainz release search, strongest signals first:
    ///   1. explicit "Artist - Title" / "Title by Artist" split          (^8)
    ///   2. the words spread across album title AND artist ("olivia rodrigo guts") (^6)
    ///   3. the whole text as an album title or artist name               (^4 / ^3)
    ///   4. every word in the album title, or every word in the artist name
    var luceneReleaseQuery: String {
        let phrase = Self.luceneEscaped(text)
        let words = tokens.map(Self.luceneEscaped).joined(separator: " ")
        let allWords = tokens.map(Self.luceneEscaped).joined(separator: " AND ")

        var clauses: [String] = []
        if let artist = explicitArtist, let title = explicitTitle {
            clauses.append("(artist:\"\(Self.luceneEscaped(artist))\" AND release:\"\(Self.luceneEscaped(title))\")^8")
        }
        // Every way of splitting the words into artist + album, in either order
        // ("fleetwood mac | rumours", "rumours | fleetwood mac", …). An exact
        // split is the best possible match, so it gets the highest boost.
        // Capped at 6 words: at most 10 extra clauses.
        let escapedTokens = tokens.map(Self.luceneEscaped)
        if escapedTokens.count > 1, escapedTokens.count <= 6, explicitArtist == nil {
            for k in 1..<escapedTokens.count {
                let head = escapedTokens[..<k].joined(separator: " ")
                let tail = escapedTokens[k...].joined(separator: " ")
                clauses.append("(artist:\"\(head)\" AND release:\"\(tail)\")^10")
                clauses.append("(release:\"\(head)\" AND artist:\"\(tail)\")^10")
            }
        }
        clauses.append("release:\"\(phrase)\"^4")
        clauses.append("artist:\"\(phrase)\"^3")
        if tokens.count > 1 {
            // Strongest general signal for multi-word text, so it outranks titles
            // that merely contain the whole phrase ("Fleetwood Mac Rumours: Solo Cello").
            clauses.append("(release:(\(words)) AND artist:(\(words)))^6")
        }
        clauses.append("release:(\(allWords))")
        clauses.append("artist:(\(allWords))")
        return clauses.joined(separator: " OR ")
    }

    /// Escapes Lucene's special characters so user text can't change the query.
    static func luceneEscaped(_ text: String) -> String {
        let special: Set<Character> = ["+", "-", "&", "|", "!", "(", ")", "{", "}", "[", "]",
                                       "^", "\"", "~", "*", "?", ":", "\\", "/"]
        var out = ""
        for ch in text {
            if special.contains(ch) { out.append("\\") }
            out.append(ch)
        }
        // A bare AND / OR / NOT would be read as an operator.
        switch out {
        case "AND", "OR", "NOT": return out.lowercased()
        default: return out
        }
    }

    // MARK: - Relevance

    /// How well a result matches, higher is better. Matching is on whole words,
    /// except the last word, which may be a prefix (the user may still be typing).
    func relevance(title: String, artist: String) -> Double {
        guard !tokens.isEmpty else { return 0 }
        let titleTokens = Self.normalizedTokens(title)
        let artistTokens = Self.normalizedTokens(artist)
        let coverage = coverage(titleTokens: titleTokens, artistTokens: artistTokens)

        let q = tokens.joined(separator: " ")
        let t = titleTokens.joined(separator: " ")
        let a = artistTokens.joined(separator: " ")

        // Match-quality bonus: only the strongest applies, so a result that is
        // e.g. both album "GUTS" and artist "GUTS" isn't counted three times.
        var bonus: Double = 0
        if let artist = explicitArtist, let title = explicitTitle,
           Self.normalized(artist) == a, Self.normalized(title) == t {
            bonus = 10                                             // "Artist - Album" exact
        } else if q == "\(a) \(t)" || q == "\(t) \(a)" {
            bonus = 8                                              // both names, either order
        } else if q == t {
            bonus = 6                                              // exact album
        } else if q == a {
            bonus = 5                                              // exact artist
        } else if !t.isEmpty, !a.isEmpty, q.contains(t), q.contains(a) {
            bonus = 4                                              // both names inside the text
        } else if !t.isEmpty, t.hasPrefix(q) {
            bonus = 2                                              // album starts with the text
        }
        var score = coverage * 10 + bonus

        // Variants are rarely the record in hand unless asked for by name.
        let variantWords = ["live", "karaoke", "tribute", "remix", "remixes", "instrumental"]
        if variantWords.contains(where: { titleTokens.contains($0) && !tokens.contains($0) }) {
            score -= 2
        }
        return score
    }

    /// The share of typed words that appear in the result (0…1).
    func coverage(title: String, artist: String) -> Double {
        coverage(titleTokens: Self.normalizedTokens(title), artistTokens: Self.normalizedTokens(artist))
    }

    private func coverage(titleTokens: [String], artistTokens: [String]) -> Double {
        guard !tokens.isEmpty else { return 0 }
        let haystack = titleTokens + artistTokens
        let matched = tokens.enumerated().filter { i, token in
            haystack.contains { i == tokens.count - 1 ? $0.hasPrefix(token) : $0 == token }
        }.count
        return Double(matched) / Double(tokens.count)
    }
}

// MARK: - Ranking merged results

extension [UnifiedSearchResult] {
    /// Studio albums first, then EPs, singles; vinyl pressings slightly ahead.
    /// Live / compilation releases only lead when the user asked for them.
    private static func releaseBoost(_ result: UnifiedSearchResult, _ query: RecordSearchQuery) -> Double {
        var boost: Double
        switch result.kind {
        case .album:       boost = 3
        case .ep:          boost = 1
        case .unknown:     boost = 0.5
        case .single:      boost = 0
        case .compilation: boost = query.tokens.contains { ["best", "greatest", "hits", "collection"].contains($0) } ? 3 : -1
        case .live:        boost = query.tokens.contains("live") ? 3 : -2
        }
        if result.isVinyl == true { boost += 1 }
        return boost
    }

    /// Apple Music orders results by popularity, which MusicBrainz can't. Its
    /// first few hits get a small, fading bonus: enough to break ties between
    /// same-named albums ("GUTS"), never enough to beat a better text match.
    private static func popularityBoost(musicKitRank: Int) -> Double {
        Swift.max(0, 2.5 * (1 - Double(musicKitRank) / 8))
    }

    /// Merges MusicKit and MusicBrainz hits, ranks them by relevance to `query`,
    /// drops weak matches when strong ones exist, and removes duplicates
    /// (same album + artist), keeping the better-ranked copy. On a tie the
    /// MusicKit copy wins because it carries artwork.
    static func ranked(
        for query: RecordSearchQuery,
        musicKit: [UnifiedSearchResult],
        musicBrainz: [UnifiedSearchResult]
    ) -> [UnifiedSearchResult] {
        let all = musicKit + musicBrainz
        let scored = all.enumerated().map { index, result in
            (result: result,
             score: query.relevance(title: result.title, artist: result.artist)
                + releaseBoost(result, query)
                + (index < musicKit.count ? popularityBoost(musicKitRank: index) : 0),
             coverage: query.coverage(title: result.title, artist: result.artist),
             index: index)
        }

        // If some results contain every word typed, hide ones that match
        // fewer than half — they're noise from the broader OR clauses.
        let hasFullMatch = scored.contains { $0.coverage >= 1 }
        let kept = scored.filter { !hasFullMatch || $0.coverage >= 0.5 }

        let sorted = kept.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.index < $1.index               // stable; MusicKit first on ties
        }

        var seen = Set<String>()
        return sorted.compactMap { item in
            let key = RecordSearchQuery.normalized(item.result.title) + "|" + RecordSearchQuery.normalized(item.result.artist)
            return seen.insert(key).inserted ? item.result : nil
        }
    }
}
