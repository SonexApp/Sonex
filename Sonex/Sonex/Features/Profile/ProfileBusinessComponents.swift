//
//  ProfileBusinessComponents.swift
//  Sonex
//
//  Small profile pieces shared by Create Profile, Edit Profile, your own
//  profile and other users' profiles:
//    SNX-95 Collector / Business picker and the claimed-venue links
//    SNX-94 "Set up your profile first" gate for Create Crate
//

import SwiftUI
import SonexShared

// MARK: - Account type (SNX-95)

/// Collector or Business, with the one-line explanation.
struct AccountTypePicker: View {
    @Binding var selection: AccountType

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Account Type")
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)

            Picker("Account Type", selection: $selection) {
                ForEach(AccountType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .pickerStyle(.segmented)

            Text("Business: record stores, listening spaces and bars can claim their venue on Discover")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension SonexUser {
    /// SNX-95: the stored account type (Collector when unset).
    var accountTypeValue: AccountType {
        accountType.flatMap(AccountType.init(rawValue:)) ?? .collector
    }
}

// MARK: - Claimed venues (SNX-95)

/// Link chips to the venue posts a Business account has claimed (approved by
/// the team). Loads itself; shows nothing when there are none. Tapping a chip
/// calls `onOpen` with the post, which the profile opens in post details.
struct ClaimedVenueLinks: View {
    let userId: String
    /// Change it to reload (e.g. when the profile tab is shown again).
    var reloadToken: Int = 0
    let onOpen: (DiscoverPost) -> Void

    @State private var venues: [DiscoverPost] = []

    var body: some View {
        Group {
            if !venues.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { chips }
                    VStack(spacing: 8) { chips }
                }
                .padding(.horizontal, 16)
            }
        }
        .task(id: "\(userId)-\(reloadToken)") {
            guard !userId.isEmpty else { return }
            // Decoration on the header: a failed load just shows no chips.
            venues = (try? await SonexDBManager.shared.fetchClaimedVenues(userId: userId)) ?? []
        }
    }

    private var chips: some View {
        ForEach(venues) { venue in
            Button { onOpen(venue) } label: {
                Label(venue.title ?? venue.type.displayName, systemImage: venue.type.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sonexEspresso)
                    .lineLimit(2)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Color.sonexAccent, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(venue.title ?? venue.type.displayName), claimed venue")
            .accessibilityHint("Opens the venue on Discover")
        }
    }
}

// MARK: - Profile setup gate (SNX-94)

/// Disables a control until the signed-in user has saved a profile
/// (username), and shows "Set up your profile first" under it.
///
///     Button("Create Crate") { … }
///         .requiresProfileSetup()
struct RequiresProfileSetup: ViewModifier {
    /// nil while checking; the control stays disabled until it's known.
    @State private var hasProfile: Bool?

    func body(content: Content) -> some View {
        VStack(spacing: 8) {
            content.disabled(hasProfile != true)
            if hasProfile == false {
                Label("Set up your profile first", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.sonexMilk.opacity(0.85))
                    .multilineTextAlignment(.center)
            }
        }
        .task { await check() }
        // Creating the profile provisions crates, which posts this.
        .onReceive(NotificationCenter.default.publisher(for: .userStatsDidChange)) { _ in
            Task { await check() }
        }
    }

    private func check() async {
        do {
            _ = try await SonexDBManager.shared.fetchCurrentUser()
            hasProfile = true
        } catch {
            hasProfile = false
        }
    }
}

extension View {
    /// SNX-94: see `RequiresProfileSetup`.
    func requiresProfileSetup() -> some View { modifier(RequiresProfileSetup()) }
}
