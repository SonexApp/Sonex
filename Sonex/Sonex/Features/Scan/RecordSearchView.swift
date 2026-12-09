//
//  RecordSearchView.swift
//  Sonex
//
//  Step 1 of the registration flow.
//  One search bar (SNX-19): the user types an album, an artist, or both.
//  Results come from Apple Music (MusicKit) and MusicBrainz, ranked by match.
//  A retail barcode (scanned on the Tap tab, or typed) is looked up exactly (SNX-92).
//  Selecting a result stores the basic metadata and advances to CoverSelectionView.
//

import SwiftUI
import SonexShared
import MusicKit

struct RecordSearchView: View {
    @Bindable var registrationData: VinylRegistrationData

    @State private var query: String = ""
    @State private var results: [UnifiedSearchResult] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    /// The catalog couldn't be reached (not the same as "no match").
    @State private var barcodeSearchFailed = false
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var isQueryFocused: Bool

    @State private var musicBrainzManager = MusicBrainzAPIManager.shared
    @State private var musicKitManager = MusicKitSearchManager.shared

    var body: some View {
        VStack(spacing: 0) {
            searchBarSection
            Divider().background(Color.sonexMilk.opacity(0.15))
            resultsSection
        }
        .onAppear {
            // Seeded from a wishlist album (SNX-64): search for it right away.
            if query.isEmpty, !registrationData.title.isEmpty {
                query = registrationData.artist.isEmpty
                    ? registrationData.title
                    : "\(registrationData.artist) - \(registrationData.title)"
            } else if query.isEmpty, !registrationData.barcode.isEmpty {
                query = registrationData.barcode // scanned on the Tap tab
            }
            isQueryFocused = RetailBarcode.normalize(query) == nil
        }
        .task {
            await musicKitManager.requestAuthorization()
        }
    }

    // MARK: - Search Bar

    private var searchBarSection: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.sonexMilk.opacity(0.5))

            TextField("Album, artist, or barcode", text: $query)
                .focused($isQueryFocused)
                .foregroundStyle(Color.sonexMilk)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onChange(of: query) { _, newValue in
                    scheduleSearch(for: newValue)
                }
                .onSubmit {
                    performSearch(for: query)
                }

            if isSearching {
                ProgressView()
                    .scaleEffect(0.8)
                    .tint(Color.sonexMilk.opacity(0.6))
            } else if !query.isEmpty {
                Button {
                    query = ""
                    results = []
                    hasSearched = false
                    searchTask?.cancel()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.sonexMilk.opacity(0.4))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color.sonexSurface)
    }

    // MARK: - Results

    @ViewBuilder
    private var resultsSection: some View {
        if !hasSearched && query.isEmpty {
            emptyStateView
        } else if isSearching && results.isEmpty {
            searchingView
        } else if hasSearched && results.isEmpty {
            if let barcode = RetailBarcode.normalize(query) {
                noBarcodeMatchView(barcode)
            } else {
                noResultsView
            }
        } else {
            resultsList
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "record.circle")
                .font(.system(size: 56))
                .foregroundStyle(Color.sonexAccent.opacity(0.6))
            Text("Search for a record")
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundStyle(Color.sonexMilk)
            Text("Type an album, an artist, or both — like \u{201C}Olivia Rodrigo GUTS\u{201D}. Add \u{201C} - \u{201D} between them to be exact: \u{201C}Olivia Rodrigo - GUTS\u{201D}.")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 48)
            Spacer()
        }
    }

    private var searchingView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView()
                .scaleEffect(1.4)
                .tint(Color.sonexAccent)
            Text("Searching…")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.6))
            Spacer()
        }
    }

    private var noResultsView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "questionmark.circle")
                .font(.system(size: 48))
                .foregroundStyle(Color.sonexMilk.opacity(0.3))
            Text("No results found")
                .font(.headline)
                .foregroundStyle(Color.sonexMilk.opacity(0.8))
            Text("Try a different spelling, fewer words, or \u{201C}Artist - Album\u{201D}.")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 48)

            // Allow continuing with manual entry
            Button {
                commitManualEntry()
            } label: {
                Text("Continue with \"\(query)\"")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.sonexAccent)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(Color.sonexAccent.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
            }
            .padding(.top, 8)

            Spacer()
        }
    }

    private func noBarcodeMatchView(_ barcode: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "barcode")
                .font(.system(size: 48))
                .foregroundStyle(Color.sonexMilk.opacity(0.4))
            Text(barcodeSearchFailed ? "Couldn't reach the catalog" : "No album with this barcode yet")
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)
            Text(barcodeSearchFailed ? "Check your connection and try again."
                                     : "Search by name instead. The barcode \(barcode) is kept for your record.")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 48)
            Button(barcodeSearchFailed ? "Try Again" : "Search by Name") {
                if barcodeSearchFailed {
                    performSearch(for: query)
                } else {
                    registrationData.barcode = barcode
                    query = ""
                    isQueryFocused = true
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.sonexAccent)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(Color.sonexAccent.opacity(0.15), in: Capsule())
            Spacer()
        }
    }

    private var resultsList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(results) { result in
                    resultRow(result)
                    Divider().background(Color.sonexMilk.opacity(0.08))
                }
            }
            .padding(.bottom, 40)
        }
    }

    private func resultRow(_ result: UnifiedSearchResult) -> some View {
        Button {
            selectResult(result)
        } label: {
            HStack(spacing: 14) {
                // Artwork / placeholder
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.sonexSurface)
                        .frame(width: 52, height: 52)

                    if let artURL = result.artworkURL {
                        AsyncImage(url: artURL) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 52, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                            default:
                                Image(systemName: "record.circle")
                                    .font(.title2)
                                    .foregroundStyle(Color.sonexAccent.opacity(0.7))
                            }
                        }
                    } else {
                        Image(systemName: "record.circle")
                            .font(.title2)
                            .foregroundStyle(Color.sonexAccent.opacity(0.7))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(result.title)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.sonexMilk)
                            .lineLimit(1)

                        // Source badge
                        if result.source == .musicKit {
                            Image(systemName: "applelogo")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.sonexAccent.opacity(0.85))
                        }
                    }

                    Text(result.artist)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if let year = result.year {
                            Text(String(year))
                                .font(.caption2)
                                .foregroundStyle(Color.sonexMilk.opacity(0.45))
                        }
                        if let label = result.label {
                            if result.year != nil {
                                Circle()
                                    .fill(Color.sonexMilk.opacity(0.3))
                                    .frame(width: 3, height: 3)
                            }
                            Text(label)
                                .font(.caption2)
                                .foregroundStyle(Color.sonexMilk.opacity(0.45))
                                .lineLimit(1)
                        }
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.3))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Logic

    private func scheduleSearch(for newQuery: String) {
        searchTask?.cancel()
        guard RecordSearchQuery(newQuery).isSearchable else {
            if newQuery.isEmpty {
                results = []
                hasSearched = false
            }
            return
        }
        searchTask = Task {
            // MusicBrainz allows ~1 request/second; don't fire on every keystroke.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            performSearch(for: newQuery)
        }
    }

    private func performSearch(for searchQuery: String) {
        let parsed = RecordSearchQuery(searchQuery)
        guard parsed.isSearchable else { return }

        searchTask?.cancel()
        isSearching = true
        hasSearched = false

        if let barcode = RetailBarcode.normalize(searchQuery) {
            searchTask = Task {
                var found: [MusicBrainzRelease] = []
                var failed = false
                do { found = try await musicBrainzManager.searchReleases(barcode: barcode) } catch { failed = true }
                guard !Task.isCancelled else { return }
                results = found.map(UnifiedSearchResult.init(from:))
                barcodeSearchFailed = failed
                hasSearched = true
                isSearching = false
            }
            return
        }

        searchTask = Task {
            // Both sources take the same parsed query and run concurrently.
            // A MusicBrainz failure (e.g. rate limit) still shows Apple Music hits.
            async let mkResults = musicKitManager.searchAlbums(matching: parsed)
            async let mbReleases = (try? musicBrainzManager.searchReleases(matching: parsed)) ?? []

            let (mk, mb) = await (mkResults, mbReleases)
            let ranked = [UnifiedSearchResult].ranked(
                for: parsed,
                musicKit: mk,
                musicBrainz: mb.map(UnifiedSearchResult.init(from:))
            )

            await MainActor.run {
                guard !Task.isCancelled else { return }
                results = ranked
                hasSearched = true
                isSearching = false
            }
        }
    }

    private func selectResult(_ result: UnifiedSearchResult) {
        isQueryFocused = false

        registrationData.title  = result.title
        registrationData.artist = result.artist
        registrationData.format = "Vinyl"

        if let year = result.year { registrationData.year = year }
        if let label = result.label, registrationData.label.isEmpty { registrationData.label = label }

        // Carry artwork URL through for MusicKit results so CoverSelectionView
        // can use it as the default option even before a MusicBrainz ID is resolved.
        if let artURL = result.artworkURL {
            registrationData.coverArtUrl = artURL.absoluteString
        }

        // Catalog number and barcode are left for the user to type from their
        // own copy: a search hit is one pressing of many, so pre-filling them
        // recorded another pressing's codes (owner report, Nov 21). A barcode
        // the user scanned or typed is from their own copy, so it's kept.
        if let barcode = RetailBarcode.normalize(query) { registrationData.barcode = barcode }
        if let mbRelease = result.musicBrainzRelease {
            registrationData.musicBrainzId = mbRelease.id
        }

        registrationData.nextStep() // → coverSelect
    }

    /// Lets the user proceed when nothing was found, using the same
    /// "Artist - Album" / "Album by Artist" split as the search itself.
    private func commitManualEntry() {
        isQueryFocused = false
        let parsed = RecordSearchQuery(query)
        if let artist = parsed.explicitArtist, let title = parsed.explicitTitle {
            registrationData.artist = artist
            registrationData.title = title
        } else {
            registrationData.title = parsed.text
        }
        registrationData.format = "Vinyl"
        registrationData.nextStep()
    }
}

#Preview {
    @Previewable @State var sample = VinylRegistrationData()
    NavigationStack {
        ZStack {
            SonexBackdrop()
            RecordSearchView(registrationData: sample)
        }
        .toolbarBackground(Color.sonexBackground, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}
