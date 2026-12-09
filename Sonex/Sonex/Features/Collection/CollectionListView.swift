//
//  CollectionListView.swift
//  Sonex
//
//  Created by Ricardo Payares on 4/8/26.
//

import SwiftUI
import SonexShared

// MARK: - Search Result Data Structure
struct VinylSearchResult: Identifiable {
    let id = UUID()
    let vinyl: VinylEntry
    let crateName: String
}

struct CollectionListView: View {
    @State private var crates: [CrateWithCount] = []
    @State private var isLoading = true
    @State private var searchText = ""
    @State private var showingAddCrate = false
    @State private var totalRecords = 0
    @State private var searchResults: [VinylSearchResult] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    /// VIS-27: search is a button beside the stats that opens into a field.
    @State private var isSearchOpen = false
    @FocusState private var isSearchFocused: Bool
    
    private let columns = [
        GridItem(.flexible()),
        GridItem(.flexible())
    ]
    
    var filteredCrates: [CrateWithCount] {
        let filtered = searchText.isEmpty ? crates : crates.filter { crate in
            crate.name.localizedCaseInsensitiveContains(searchText)
        }
        
        // Sort with priority crates first (Unsorted, For Sale, Wishlist)
        return filtered.sorted { lhs, rhs in
            let priorityOrder = ["Unsorted", "For Sale", "Wishlist"]
            
            let lhsIndex = priorityOrder.firstIndex(of: lhs.name) ?? Int.max
            let rhsIndex = priorityOrder.firstIndex(of: rhs.name) ?? Int.max
            
            if lhsIndex != rhsIndex {
                return lhsIndex < rhsIndex
            }
            
            // For non-priority crates, sort by sortOrder then by name
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            
            return lhs.name < rhs.name
        }
    }
    
    var body: some View {
        ZStack {
            TabBackdrop(tab: .collection)
            
            VStack(spacing: 0) {
                if !SonexDBManager.shared.isOnline {
                    // REQ-17: the collection and covers work offline; other tabs need a connection.
                    Label("Offline — showing your saved collection", systemImage: "wifi.slash")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.sonexMilk.opacity(0.8))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color.sonexMilk.opacity(0.08))
                        .accessibilityAddTraits(.isStaticText)
                }

                headerRow

                // Content based on search state
                if !searchText.isEmpty {
                    // Search results view
                    VStack(spacing: 0) {
                        // Search results header
                        HStack {
                            Text("SEARCH RESULTS")
                                .font(.caption)
                                .foregroundColor(Color.sonexMilk.opacity(0.6))
                                .fontWeight(.medium)
                            
                            if isSearching {
                                ProgressView()
                                    .scaleEffect(0.7)
                                    .tint(Color.sonexAccent)
                                    .padding(.leading, 8)
                            }
                            
                            Spacer()
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 16)
                        
                        // Search results list
                        if searchResults.isEmpty && !isSearching {
                            VStack(spacing: 12) {
                                Image(systemName: "music.note.list")
                                    .font(.title2)
                                    .foregroundColor(Color.sonexMilk.opacity(0.4))
                                Text("No records found")
                                    .font(.headline)
                                    .foregroundColor(Color.sonexMilk.opacity(0.6))
                                Text("Try adjusting your search terms")
                                    .font(.caption)
                                    .foregroundColor(Color.sonexMilk.opacity(0.4))
                            }
                            .frame(maxHeight: .infinity)
                            .padding()
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 12) {
                                    ForEach(searchResults) { result in
                                        SearchResultRowView(result: result)
                                    }
                                }
                                .padding(.horizontal, 24)
                                .padding(.bottom, 100) // Space for dock and FAB
                            }
                        }
                    }
                } else {
                    // Crates grid
                    if isLoading {
                        Spacer()
                        ProgressView()
                            .tint(Color.sonexAccent)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 16) {
                                ForEach(filteredCrates) { crate in
                                    NavigationLink(destination: SingleCrateView(crate: crate)) {
                                        CrateView(crate: crate)
                                    }
                                    .buttonStyle(CratePressStyle())
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.bottom, 100) // Space for dock and FAB
                        }
                    }
                }
            }
            
            // Floating Add Button
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button(action: {
                        showingAddCrate = true
                    }) {
                        Image(systemName: "plus")
                            .font(.title2)
                            .fontWeight(.medium)
                            .foregroundColor(Color.sonexMilk)
                            .frame(width: 56, height: 56)
                            // Same Spicy + button as Discover (retro theme).
                            .background(LinearGradient.sonexSecondaryGradient)
                            .clipShape(Circle())
                            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                    }
                    .padding(.trailing, 24)
                    .padding(.bottom, 120) // Above the dock
                }
            }
        }
        .navigationTitle("Your Crates")
        .navigationBarTitleDisplayMode(.large)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            await loadCrates()
        }
        .refreshable {
            await loadCrates(forceRefresh: true)
        }
        // BUG-14: crate counts and album stacks must reflect deletions.
        .onReceive(NotificationCenter.default.publisher(for: .collectionDidChange)) { _ in
            Task { await loadCrates(forceRefresh: true) }
        }
        .sheet(isPresented: $showingAddCrate) {
            AddCrateSheet {
                Task {
                    await loadCrates(forceRefresh: true)
                }
            }
        }
    }
    
    /// Stats and search share one row, so the crates start higher up (VIS-27).
    private var headerRow: some View {
        HStack(spacing: 16) {
            if isSearchOpen {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                    TextField("Search your crates", text: $searchText)
                        .focused($isSearchFocused)
                        .foregroundStyle(Color.sonexMilk)
                        .tint(Color.sonexAccent)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Color.sonexSurface.opacity(0.92), in: Capsule())
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                StatView(label: "RECORDS", value: "\(totalRecords)", color: Color.sonexMilk)
                StatView(label: "CRATES", value: "\(crates.count)", color: Color.sonexMilk)
                Spacer()
            }

            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { isSearchOpen.toggle() }
                if isSearchOpen { isSearchFocused = true } else { searchText = "" }
            } label: {
                Image(systemName: isSearchOpen ? "xmark" : "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.sonexMilk)
                    .frame(width: 44, height: 44)
                    .background(Color.sonexSurface.opacity(0.92), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSearchOpen ? "Close search" : "Search your crates")
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .onChange(of: searchText) { performSearchWithDebounce() }
        // A search typed before the crates finished loading found nothing;
        // run it again once they arrive.
        .onChange(of: crates.map(\.id)) {
            if !searchText.isEmpty { performSearchWithDebounce() }
        }
    }

    @MainActor
    private func loadCrates(forceRefresh: Bool = false) async {
        isLoading = true
        
        do {
            print("📦 Loading crates with forceRefresh: \(forceRefresh)")
            
            // Use the new bulk fetch method that gets crates with their record counts
            async let cratesWithCountsTask = SonexDBManager.shared.fetchCratesWithCounts(forceRefresh: forceRefresh)
            async let totalRecordsTask = SonexDBManager.shared.fetchTotalUserRecords(forceRefresh: forceRefresh)
            
            // Execute both queries concurrently
            let cratesWithCounts = try await cratesWithCountsTask
            let userTotalRecords = try await totalRecordsTask
            
            print("✅ Successfully loaded \(cratesWithCounts.count) crates with \(userTotalRecords) total records")
            
            // Assign the crates with counts directly
            crates = cratesWithCounts
            totalRecords = userTotalRecords
            
        } catch {
            print("❌ Failed to load crates: \(error)")
            
            // Print more detailed error information
            if let decodingError = error as? DecodingError {
                switch decodingError {
                case .typeMismatch(let type, let context):
                    print("🔍 Type mismatch - Expected: \(type), Context: \(context)")
                case .valueNotFound(let value, let context):
                    print("🔍 Value not found - Value: \(value), Context: \(context)")
                case .keyNotFound(let key, let context):
                    print("🔍 Key not found - Key: \(key), Context: \(context)")
                case .dataCorrupted(let context):
                    print("🔍 Data corrupted - Context: \(context)")
                @unknown default:
                    print("🔍 Unknown decoding error: \(decodingError)")
                }
            }
            
            // For offline functionality, try to load from cache
            do {
                print("🔄 Attempting to load cached crates...")
                crates = try await SonexDBManager.shared.fetchCratesWithCounts(forceRefresh: false)
                totalRecords = crates.reduce(0) { total, crate in
                    total + crate.recordCount
                }
                print("✅ Successfully loaded \(crates.count) cached crates")
            } catch {
                print("❌ Failed to load cached crates: \(error)")
                // Keep existing data if available
            }
        }
        
        isLoading = false
    }
    
    // MARK: - Search Methods
    
    private func performSearchWithDebounce() {
        // Cancel any existing search task
        searchTask?.cancel()
        
        // Create a new debounced search task
        searchTask = Task {
            // Wait for 300ms to debounce
            try? await Task.sleep(nanoseconds: 300_000_000)
            
            // Check if the task was cancelled
            guard !Task.isCancelled else { return }
            
            await searchVinylEntries()
        }
    }
    
    private func performSearch() {
        Task {
            await searchVinylEntries()
        }
    }
    
    @MainActor
    private func searchVinylEntries() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Clear results if query is empty
        guard !query.isEmpty else {
            searchResults = []
            return
        }
        
        // Don't search if query is too short
        guard query.count >= 2 else {
            return
        }
        
        isSearching = true
        searchResults = []
        
        do {
            print("🔍 Starting search for query: '\(query)'")
            
            // Get all crates excluding "For Sale"
            let allCrates = crates.filter { $0.name != "For Sale" }
            
            var allResults: [VinylSearchResult] = []
            
            // Search through each crate
            for crate in allCrates {
                do {
                    let vinylEntries = try await SonexDBManager.shared.fetchVinylEntries(inCrate: crate.id)
                    
                    // Filter vinyl entries that match the search query
                    let matchingEntries = vinylEntries.filter { vinyl in
                        vinyl.title.localizedCaseInsensitiveContains(query) ||
                        vinyl.artist.localizedCaseInsensitiveContains(query)
                    }
                    
                    // Convert to search results
                    let resultsFromCrate = matchingEntries.map { vinyl in
                        VinylSearchResult(vinyl: vinyl, crateName: crate.name)
                    }
                    
                    allResults.append(contentsOf: resultsFromCrate)
                    
                    print("✅ Found \(matchingEntries.count) matches in crate '\(crate.name)'")
                    
                } catch {
                    print("❌ Failed to search in crate '\(crate.name)': \(error)")
                }
            }
            
            // Sort results by artist, then by title
            allResults.sort { lhs, rhs in
                if lhs.vinyl.artist != rhs.vinyl.artist {
                    return lhs.vinyl.artist < rhs.vinyl.artist
                }
                return lhs.vinyl.title < rhs.vinyl.title
            }
            
            searchResults = allResults
            print("✅ Search completed. Found \(allResults.count) total matches")
            
        } catch {
            print("❌ Search failed: \(error)")
            searchResults = []
        }
        
        isSearching = false
    }
}

// MARK: - Supporting Views

struct SearchResultRowView: View {
    let result: VinylSearchResult
    
    var body: some View {
        NavigationLink(destination: AlbumDetailsView(vinyl: result.vinyl)) {
            HStack(spacing: 12) {
                // Album artwork placeholder
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.sonexSurface)
                    .frame(width: 50, height: 50)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.sonexMilk.opacity(0.1), lineWidth: 0.5)
                    )
                    .overlay {
                        if let coverArtUrl = result.vinyl.coverArtUrl, !coverArtUrl.isEmpty {
                            // Disk-cached so search results show covers offline (SNX-30).
                            CachedAsyncImageView(url: coverArtUrl) {
                                Image(systemName: "music.note")
                                    .font(.title3)
                                    .foregroundColor(Color.sonexMilk.opacity(0.4))
                            }
                            .aspectRatio(contentMode: .fill)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else {
                            Image(systemName: "music.note")
                                .font(.title3)
                                .foregroundColor(Color.sonexMilk.opacity(0.4))
                        }
                    }
                
                // Album info
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.vinyl.title)
                        .font(.headline)
                        .foregroundColor(Color.sonexMilk)
                        .lineLimit(1)
                    
                    Text(result.vinyl.artist)
                        .font(.subheadline)
                        .foregroundColor(Color.sonexAccent)
                        .lineLimit(1)
                    
                    HStack(spacing: 4) {
                        Text("in \(result.crateName)")
                            .font(.caption)
                            .foregroundColor(Color.sonexMilk.opacity(0.6))
                        
                        if let year = result.vinyl.year {
                            Text("•")
                                .font(.caption)
                                .foregroundColor(Color.sonexMilk.opacity(0.4))
                            
                            Text(String(year))
                                .font(.caption)
                                .foregroundColor(Color.sonexMilk.opacity(0.6))
                        }
                    }
                }
                
                Spacer()
                
                // Navigation arrow
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(Color.sonexMilk.opacity(0.3))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.sonexSurface)
            .cornerRadius(12)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.sonexMilk.opacity(0.1), lineWidth: 0.5)
            )
        }
        .buttonStyle(PlainButtonStyle())
    }
}

struct StatView: View {
    let label: String
    let value: String
    let color: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundColor(Color.sonexMilk.opacity(0.6))
                .fontWeight(.medium)
            
            Text(value)
                .font(.subheadline)
                .foregroundColor(color)
                .fontWeight(.semibold)
        }
    }
}

/// A crate on the Crates tab (VIS-16): the painted crate with its first
/// covers peeking out. Covers come from the offline collection cache.
struct CrateView: View {
    let crate: CrateWithCount
    @State private var coverURLs: [String] = []

    var body: some View {
        PaintedCrateView(name: crate.name, recordCount: crate.recordCount, coverURLs: coverURLs)
            .task(id: "\(crate.id)-\(crate.recordCount)") {
                guard crate.recordCount > 0,
                      let entries = try? await SonexDBManager.shared.fetchVinylEntries(inCrate: crate.id) else {
                    coverURLs = []
                    return
                }
                coverURLs = Array(entries.compactMap(\.coverArtUrl).prefix(4))
            }
    }
}

struct AddCrateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var crateName = ""
    @State private var isCreating = false
    @State private var errorMessage: String?
    
    let onCrateCreated: () -> Void
    
    init(onCrateCreated: @escaping () -> Void = {}) {
        self.onCrateCreated = onCrateCreated
    }
    
    var body: some View {
        NavigationView {
            ZStack {
                SonexBackdrop()
                
                VStack(spacing: 24) {
                    Text("Create a new crate to organize your vinyl collection")
                        .font(.body)
                        .foregroundColor(Color.sonexMilk.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Crate Name")
                            .font(.headline)
                            .foregroundColor(Color.sonexMilk)
                        
                        TextField("Enter crate name", text: $crateName)
                            .textFieldStyle(PlainTextFieldStyle())
                            .foregroundColor(Color.sonexMilk)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color.sonexSurface)
                            .cornerRadius(8)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Color.sonexMilk.opacity(0.1), lineWidth: 0.5)
                            )
                    }
                    .padding(.horizontal)
                    
                    Spacer()
                    
                    Button(action: createCrate) {
                        HStack {
                            if isCreating {
                                ProgressView()
                                    .scaleEffect(0.8)
                                    .tint(Color.sonexMilk)
                            } else {
                                Image(systemName: "plus")
                            }
                            
                            Text(isCreating ? "Creating..." : "Create Crate")
                        }
                        .font(.headline)
                        .foregroundColor(Color.sonexTextOnAccent)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.sonexAccent)
                        .cornerRadius(12)
                    }
                    .disabled(crateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreating)
                    // SNX-94: no crates until the profile exists.
                    .requiresProfileSetup()
                    .padding(.horizontal)
                }
                .padding(.vertical)
            }
            .navigationTitle("New Crate")
            .navigationBarTitleDisplayMode(.inline)
            .errorAlert($errorMessage, title: "Couldn't create crate")
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundColor(Color.sonexMilk)
                }
            }
        }
    }
    
    private func createCrate() {
        Task {
            isCreating = true
            
            do {
                let trimmedName = crateName.trimmingCharacters(in: .whitespacesAndNewlines)
                _ = try await SonexDBManager.shared.createCrate(named: trimmedName)
                await MainActor.run {
                    dismiss()
                    onCrateCreated()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            
            isCreating = false
        }
    }
}

#Preview {
    NavigationView {
        CollectionListView()
    }
    .preferredColorScheme(.dark)
}
