//
//  RecentlyAddedListView.swift
//  Sonex
//
//  VIS-17c: the Tap tab's "See all": every record you own, newest first.
//  Wishlist albums aren't included (you don't own them yet).
//

import SwiftUI
import Supabase
import SonexShared

struct RecentlyAddedListView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var records: [VinylEntry] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var detailsRecord: VinylEntry?

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                if isLoading {
                    ProgressView().tint(Color.sonexAccent)
                } else {
                    List(records) { record in
                        Button { detailsRecord = record } label: {
                            HStack(spacing: 12) {
                                CachedAsyncImageView(url: record.coverArtUrl) {
                                    RoundedRectangle(cornerRadius: CoverStyle.cornerRadius).fill(Color.sonexSurfaceElevated)
                                }
                                .scaledToFill()
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.sonexMilk)
                                    Text(record.artist).font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6))
                                }
                                Spacer()
                                if let added = SonexDate.parse(record.createdAt) {
                                    Text(added, format: .dateTime.month(.abbreviated).day())
                                        .font(.caption)
                                        .foregroundStyle(Color.sonexMilk.opacity(0.5))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Recently Added")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Color.sonexMilk)
                }
            }
            .errorAlert($errorMessage)
        }
        .sheet(item: $detailsRecord) { AlbumDetailsView(vinyl: $0) }
        .task {
            do { records = try await SonexDBManager.shared.fetchRecentlyAddedRecords(limit: nil) }
            catch { errorMessage = error.localizedDescription }
            isLoading = false
        }
    }
}

extension SonexDBManager {
    /// Owned records, newest first, without Wishlist albums (VIS-17c).
    /// Online: one query. Offline: built from the collection cache (SNX-30).
    func fetchRecentlyAddedRecords(limit: Int?) async throws -> [VinylEntry] {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        let crates = try await fetchCratesWithCounts()
        var wishlistIds = Set<String>()
        if let wishlist = crates.first(where: { $0.name == "Wishlist" }) {
            wishlistIds = Set((try? await fetchVinylEntries(inCrate: wishlist.id))?.map(\.id) ?? [])
        }

        var owned: [VinylEntry]
        if isOnline {
            let me = try await getCurrentSonexUserId()
            owned = try await supabase
                .from("vinyl_entries")
                .select()
                .eq("owner_id", value: me)
                .order("created_at", ascending: false)
                .limit((limit ?? 1000) + wishlistIds.count)
                .execute()
                .value
        } else {
            var seen = Set<String>()
            owned = []
            for crate in crates where crate.name != "Wishlist" {
                for entry in (try? await fetchVinylEntries(inCrate: crate.id)) ?? [] where seen.insert(entry.id).inserted {
                    owned.append(entry)
                }
            }
            owned.sort { ($0.createdAt ?? "") > ($1.createdAt ?? "") }
        }
        owned.removeAll { wishlistIds.contains($0.id) }
        if let limit { owned = Array(owned.prefix(limit)) }
        return owned
    }
}
