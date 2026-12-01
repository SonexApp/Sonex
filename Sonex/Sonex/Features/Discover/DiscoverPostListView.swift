//
//  DiscoverPostListView.swift
//  Sonex
//
//  Discover list (owner request, Nov 20): every active, user-made post on
//  the map (crate drops, record swaps, collection sales, scouting, DJ sets,
//  events) as a scrollable list, sorted by distance or by time. It reads the
//  map's own posts, so it follows the same rules (radius, type filter, the
//  server's location privacy) and updates live when posts are created,
//  changed or deleted (SNX-22 broadcast, `.discoverPostRemoved`).
//

import SwiftUI
import CoreLocation
import Combine
import SonexShared

struct DiscoverPostListView: View {
    let viewModel: DiscoverViewModel
    @Environment(\.dismiss) private var dismiss

    enum SortOrder: String, CaseIterable, Identifiable {
        case nearest = "Nearest"
        case soonest = "Soonest"
        var id: Self { self }
    }

    @AppStorage("discoverListSort") private var sort: SortOrder = .nearest
    @State private var selectedPost: DiscoverPost?
    /// Ticks once a minute so "Ends in…" and expired posts stay current.
    @State private var now = Date()
    @State private var showingSuggestVenue = false

    var body: some View {
        NavigationStack {
            Group {
                if posts.isEmpty {
                    emptyState
                } else {
                    List(sortedPosts) { post in
                        Button { selectedPost = post } label: {
                            DiscoverPostListRow(post: post, distance: distance(to: post), now: now)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.sonexSurface)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .refreshable { await viewModel.refreshDiscoverPosts() }
                    .animation(.default, value: sortedPosts.map(\.id))
                }
            }
            .background(Color.sonexBackground)
            .navigationTitle("Nearby Posts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .safeAreaInset(edge: .top) {
                Picker("Sort", selection: $sort) {
                    ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.sonexBackground)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                // SNX-80
                ToolbarItem(placement: .topBarLeading) {
                    Button("Suggest a Place") { showingSuggestVenue = true }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(item: $selectedPost) { post in
            DiscoverPostDetailView(post: post)
        }
        .sheet(isPresented: $showingSuggestVenue) {
            SuggestVenueView(startCenter: viewModel.userLocation.map {
                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            })
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    // MARK: - Data

    /// Active, unexpired, user-made posts the map is showing.
    private var posts: [DiscoverPost] {
        viewModel.filteredDiscoverPosts.filter { !$0.type.isPermanentVenue && $0.active && !$0.isExpired(at: now) }
    }

    private var sortedPosts: [DiscoverPost] {
        switch sort {
        case .nearest:
            return posts.sorted { (distance(to: $0) ?? .infinity) < (distance(to: $1) ?? .infinity) }
        case .soonest:
            return posts.sorted { timeKey($0) < timeKey($1) }
        }
    }

    /// Time until the next thing happens: an upcoming event's start, or when a
    /// live post (event in progress, crate drop, scouting) expires.
    private func timeKey(_ post: DiscoverPost) -> Date {
        if let start = post.startDate, start > now { return start }
        return post.endDate ?? .distantFuture
    }

    /// Metres from the user to the most precise pin this viewer may see.
    private func distance(to post: DiscoverPost) -> CLLocationDistance? {
        guard let me = viewModel.userLocation,
              let lat = post.visibleLatitude, let lng = post.visibleLongitude else { return nil }
        return CLLocation(latitude: me.latitude, longitude: me.longitude)
            .distance(from: CLLocation(latitude: lat, longitude: lng))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "map")
                .font(.system(size: 40))
                .foregroundStyle(Color.sonexMilk.opacity(0.4))
            Text("No posts nearby right now")
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)
            Text("Crate drops, swaps, DJ sets and scouting posts near you show up here.")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.6))
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Row

struct DiscoverPostListRow: View {
    let post: DiscoverPost
    let distance: CLLocationDistance?
    let now: Date

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(post.type.color.gradient)
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: post.type.icon)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Color.sonexMilk)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(post.title ?? post.type.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(post.type.displayName)
                        .foregroundStyle(post.type.color)
                    if let distance {
                        Text("·").foregroundStyle(Color.sonexMilk.opacity(0.4))
                        Text(Self.format(distance))
                            .foregroundStyle(Color.sonexMilk.opacity(0.6))
                    }
                }
                .font(.caption)

                if let timing = post.timingLabel(now: now) {
                    Label(timing, systemImage: post.timingIcon)
                        .font(.caption)
                        .foregroundStyle(isLive ? Color.sonexSuccess : Color.sonexMilk.opacity(0.6))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.sonexMilk.opacity(0.25))
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// An event that has started and not ended.
    private var isLive: Bool {
        guard let start = post.startDate, start <= now else { return false }
        return !post.isExpired(at: now)
    }

    static func format(_ meters: CLLocationDistance) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }
}
