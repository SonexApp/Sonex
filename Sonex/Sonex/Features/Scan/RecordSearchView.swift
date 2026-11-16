//
//  RecordSearchView.swift
//  Sonex
//
//  Step 1 of the registration flow.
//  User types an artist name or album title; results come from MusicBrainz.
//  Selecting a result stores the basic metadata and advances to CoverSelectionView.
//

import SwiftUI
import SonexShared
import MusicKit

struct RecordSearchView: View {
    @Bindable var registrationData: VinylRegistrationData

    enum SearchMode: String, CaseIterable {
        case artist = "Artist"
        case title  = "Album Title"

        var placeholder: String {
            switch self {
            case .artist: return "e.g. Olivia Rodrigo"
            case .title:  return "e.g. GUTS"
            }
        }

        var systemImage: String {
            switch self {
            case .artist: return "person.fill"
            case .title:  return "music.note.list"
            }
        }
    }

    @State private var searchMode: SearchMode = .artist
    @State private var query: String = ""
    @State private var results: [UnifiedSearchResult] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var isQueryFocused: Bool

    @State private var musicBrainzManager = MusicBrainzAPIManager.shared
    @State private var musicKitManager = MusicKitSearchManager.shared

    var body: some View {
        VStack(spacing: 0) {
            searchModeToggle
            searchBarSection
            Divider().background(Color.white.opacity(0.15))
            resultsSection
        }
        .onAppear {
            isQueryFocused = true
        }
        .task {
            await musicKitManager.requestAuthorization()
        }
    }

    // MARK: - Search Mode Toggle

    private var searchModeToggle: some View {
        HStack(spacing: 0) {
            ForEach(SearchMode.allCases, id: \.self) { mode in
                Button {
                    guard mode != searchMode else { return }
                    searchMode = mode
                    // Re-run the current query under the new mode
                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        scheduleSearch(for: query)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: mode.systemImage)
                            .font(.caption)
                        Text(mode.rawValue)
                            .font(.subheadline)
                            .fontWeight(.medium)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(searchMode == mode ? Color.sonexCharcoal : .white.opacity(0.55))
                    .background(searchMode == mode ? Color.sonexAmber : Color.clear)
                }
            }
        }
        .background(Color.sonexSurface)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.sonexCharcoal)
        .animation(.easeInOut(duration: 0.2), value: searchMode)
    }

    // MARK: - Search Bar

    private var searchBarSection: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.white.opacity(0.5))

            TextField(searchMode.placeholder, text: $query)
                .focused($isQueryFocused)
                .foregroundStyle(.white)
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
                    .tint(.white.opacity(0.6))
            } else if !query.isEmpty {
                Button {
                    query = ""
                    results = []
                    hasSearched = false
                    searchTask?.cancel()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.4))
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
            noResultsView
        } else {
            resultsList
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "record.circle")
                .font(.system(size: 56))
                .foregroundStyle(Color.sonexAmber.opacity(0.6))
            Text("Search for a record")
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
            Text("Type an artist name or album title to find your record in the MusicBrainz database.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.5))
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
                .tint(Color.sonexAmber)
            Text("Searching…")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
            Spacer()
        }
    }

    private var noResultsView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "questionmark.circle")
                .font(.system(size: 48))
                .foregroundStyle(.white.opacity(0.3))
            Text("No results found")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.8))
            Text("Try a different spelling or search by artist name alone.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 48)

            // Allow continuing with manual entry
            Button {
                commitManualEntry()
            } label: {
                Text("Continue with \"\(query)\"")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.sonexAmber)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(Color.sonexAmber.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
            }
            .padding(.top, 8)

            Spacer()
        }
    }

    private var resultsList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(results) { result in
                    resultRow(result)
                    Divider().background(Color.white.opacity(0.08))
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
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            default:
                                Image(systemName: "record.circle")
                                    .font(.title2)
                                    .foregroundStyle(Color.sonexAmber.opacity(0.7))
                            }
                        }
                    } else {
                        Image(systemName: "record.circle")
                            .font(.title2)
                            .foregroundStyle(Color.sonexAmber.opacity(0.7))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(result.title)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        // Source badge
                        if result.source == .musicKit {
                            Image(systemName: "applelogo")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.sonexAmber.opacity(0.85))
                        }
                    }

                    Text(result.artist)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if let year = result.year {
                            Text(String(year))
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        if let label = result.label {
                            if result.year != nil {
                                Circle()
                                    .fill(.white.opacity(0.3))
                                    .frame(width: 3, height: 3)
                            }
                            Text(label)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.45))
                                .lineLimit(1)
                        }
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.3))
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
        guard newQuery.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else {
            if newQuery.isEmpty {
                results = []
                hasSearched = false
            }
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            performSearch(for: newQuery)
        }
    }

    private func performSearch(for searchQuery: String) {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        searchTask?.cancel()
        isSearching = true
        hasSearched = false

        searchTask = Task {
            do {
                // Run MusicKit and MusicBrainz searches concurrently
                async let mkResults: [UnifiedSearchResult] = {
                    switch searchMode {
                    case .artist: return await musicKitManager.searchByArtist(trimmed)
                    case .title:  return await musicKitManager.searchByTitle(trimmed)
                    }
                }()

                async let mbReleases: [MusicBrainzRelease] = {
                    switch searchMode {
                    case .artist: return try await musicBrainzManager.searchReleasesByArtist(trimmed)
                    case .title:  return try await musicBrainzManager.searchReleasesByTitle(trimmed)
                    }
                }()

                let (mk, mb) = try await (mkResults, mbReleases)
                let mbUnified = mb.map { UnifiedSearchResult(from: $0) }

                // Merge: MusicKit first (has artwork), then MusicBrainz; de-duplicate by title+artist
                let merged = [UnifiedSearchResult].merged(musicKit: mk, musicBrainz: mbUnified)
                    .sorted { ($0.year ?? .min) > ($1.year ?? .min) }

                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    results = merged
                    hasSearched = true
                    isSearching = false
                }
            } catch {
                await MainActor.run {
                    results = []
                    hasSearched = true
                    isSearching = false
                }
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

        if let mbRelease = result.musicBrainzRelease {
            registrationData.musicBrainzId = mbRelease.id
            if let barcode = mbRelease.barcode, registrationData.barcode.isEmpty {
                registrationData.barcode = barcode
            }
            if let catNo = mbRelease.labelInfo?.first?.catalogNumber,
               registrationData.catalogNumber.isEmpty {
                registrationData.catalogNumber = catNo
            }
        }

        registrationData.nextStep() // → coverSelect
    }

    /// Lets the user proceed when no Musicbrainz result was found,
    /// splitting "Artist - Title" style queries automatically.
    private func commitManualEntry() {
        isQueryFocused = false
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Try splitting on " - " to extract artist vs title
        let parts = trimmed.components(separatedBy: " - ")
        if parts.count >= 2 {
            registrationData.artist = parts[0].trimmingCharacters(in: .whitespaces)
            registrationData.title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
        } else {
            registrationData.title = trimmed
        }
        registrationData.format = "Vinyl"
        registrationData.nextStep()
    }
}

#Preview {
    @Previewable @State var sample = VinylRegistrationData()
    NavigationStack {
        ZStack {
            Color.sonexCharcoal.ignoresSafeArea()
            RecordSearchView(registrationData: sample)
        }
        .toolbarBackground(Color.sonexCharcoal, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}
