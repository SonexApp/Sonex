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
//  SNX-103: an All / Following switch. It sets the shared view model's
//  filter, so the server re-fetches and the map shows the same posts.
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
                // Side by side, stacked at large text sizes.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { sortPicker; followingPicker }
                    VStack(spacing: 8) { sortPicker; followingPicker }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.sonexBackground)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(item: $selectedPost) { post in
            DiscoverPostDetailView(post: post)
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    // MARK: - Data

    private var sortPicker: some View {
        Picker("Sort", selection: $sort) {
            ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// SNX-103: All / Following.
    private var followingPicker: some View {
        Picker("Show", selection: Binding(get: { viewModel.followingOnly },
                                          set: { viewModel.followingOnly = $0 })) {
            Text("All").tag(false)
            Text("Following").tag(true)
        }
        .pickerStyle(.segmented)
    }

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
            Image(systemName: viewModel.followingOnly ? "person.2" : "map")
                .font(.system(size: 40))
                .foregroundStyle(Color.sonexMilk.opacity(0.4))
                .accessibilityHidden(true)
            Text(viewModel.followingOnly ? "No posts nearby from people you follow" : "No posts nearby right now")
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)
                .multilineTextAlignment(.center)
            Text(viewModel.followingOnly
                 ? "Try a wider radius on the map, or switch to All."
                 : "Crate drops, swaps, DJ sets and scouting posts near you show up here.")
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
                        .foregroundStyle(post.isLive(at: now) ? Color.sonexSuccess : Color.sonexMilk.opacity(0.6))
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

    /// Always miles (owner, Dec 9): "0.3 mi", "2.4 mi"; very close posts read "< 0.1 mi".
    static func format(_ meters: CLLocationDistance) -> String {
        let miles = meters / DiscoverViewModel.metersPerMile
        if miles < 0.1 { return "< 0.1 mi" }
        return "\(miles.formatted(.number.precision(.fractionLength(1)))) mi"
    }
}
