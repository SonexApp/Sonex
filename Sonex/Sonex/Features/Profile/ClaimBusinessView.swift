//
//  ClaimBusinessView.swift
//  Sonex
//
//  SNX-97: a Business account asks the Sonex team to link a venue post
//  (record store, listening space, dancing bar) to its profile. Opened from
//  the profile header ("Claim your venue") or from a venue's post details,
//  which passes the post in. The team reviews the claim (SNX-106); the phone
//  number and name are only for them.
//

import SwiftUI
import SonexShared

struct ClaimBusinessView: View {
    /// - Parameter post: the venue to claim, when opened from its post details.
    init(post: DiscoverPost? = nil) {
        self.preselectedPost = post
        _venue = State(initialValue: post)
    }

    private let preselectedPost: DiscoverPost?
    private let db = SonexDBManager.shared

    @Environment(\.dismiss) private var dismiss

    /// nil until loaded.
    @State private var currentUser: SonexUser?
    @State private var isLoadingUser = true
    @State private var showingEditProfile = false

    @State private var venue: DiscoverPost?
    @State private var searchText = ""
    @State private var searchResults: [DiscoverPost] = []
    @State private var isSearching = false

    @State private var businessPhone = ""
    @State private var fullName = ""
    @State private var isSubmitting = false
    @State private var submitError: String?
    @State private var didSubmit = false

    @State private var myClaims: [BusinessClaim] = []

    private enum Field: Hashable { case search, phone, name }
    @FocusState private var focusedField: Field?

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                if isLoadingUser {
                    ProgressView().tint(Color.sonexAccent)
                } else if let currentUser, currentUser.isBusiness {
                    claimForm
                } else {
                    collectorPrompt
                }
            }
            .navigationTitle("Claim Your Venue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.foregroundStyle(Color.sonexMilk)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }.fontWeight(.semibold)
                }
            }
        }
        .sheet(isPresented: $showingEditProfile, onDismiss: { Task { await loadUser() } }) {
            if let currentUser {
                EditProfileView(userProfile: currentUser) { showingEditProfile = false }
            }
        }
        .task { await loadUser() }
    }

    // MARK: - Collector

    /// Only Business accounts can claim (the server checks too).
    private var collectorPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: "storefront")
                .font(.largeTitle)
                .foregroundStyle(Color.sonexAccent)
                .accessibilityHidden(true)
            Text("Claiming a venue needs a Business account")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.sonexMilk)
                .multilineTextAlignment(.center)
            Text("Record stores, listening spaces and bars can switch their account type to Business in Edit Profile, then claim their venue here.")
                .font(.body)
                .foregroundStyle(Color.sonexMilk.opacity(0.8))
                .multilineTextAlignment(.center)
            if currentUser != nil {
                Button { showingEditProfile = true } label: {
                    Text("Open Edit Profile")
                        .font(.headline)
                        .foregroundStyle(Color.sonexEspresso)
                        .padding(.horizontal, 24)
                        .frame(minHeight: 50)
                        .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 14))
                }
            } else {
                Text("Set up your profile first.")
                    .font(.callout)
                    .foregroundStyle(Color.sonexMilk.opacity(0.8))
            }
        }
        .padding(32)
    }

    // MARK: - Form

    private var claimForm: some View {
        ScrollView {
            VStack(spacing: 20) {
                SonexCard(title: "Venue") { venueSection }

                SonexCard(title: "Business Details") {
                    VStack(alignment: .leading, spacing: 14) {
                        labeledField("Business phone") {
                            TextField("(555) 555-0100", text: $businessPhone)
                                .keyboardType(.phonePad)
                                .textContentType(.telephoneNumber)
                                .focused($focusedField, equals: .phone)
                                .sonexFieldStyle()
                        }
                        if !businessPhone.isEmpty && !BusinessClaimInput.isValidPhone(businessPhone) {
                            inlineHint("Use 7 to 20 digits; spaces, + ( ) - and . are fine.")
                        }
                        labeledField("Your full name") {
                            TextField("Full legal name", text: $fullName)
                                .textContentType(.name)
                                .submitLabel(.done)
                                .focused($focusedField, equals: .name)
                                .onSubmit { focusedField = nil }
                                .sonexFieldStyle()
                        }
                        Text("You're claiming on the business's behalf.")
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    }
                }

                Text("The Sonex team reviews claims, usually within 24 hours. Your phone number and name are only seen by the team.")
                    .font(.footnote)
                    .foregroundStyle(Color.sonexMilk.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if let submitError {
                    Label(submitError, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.sonexError)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isStaticText)
                }
                if didSubmit {
                    Label("Claim sent. We'll review it soon.", systemImage: "checkmark.seal.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.sonexAccent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                ExchangeSubmitButton(title: "Submit Claim", busyTitle: "Sending…",
                                     isEnabled: canSubmit, isBusy: isSubmitting) {
                    Task { await submit() }
                }

                if !myClaims.isEmpty {
                    SonexCard(title: "Your Claims") { claimsList }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .task { await loadClaims() }
    }

    @ViewBuilder
    private var venueSection: some View {
        if let venue {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: venue.type.icon)
                        .font(.title3)
                        .foregroundStyle(venue.type.color)
                        .frame(width: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(venue.title ?? venue.type.displayName)
                            .font(.headline)
                            .foregroundStyle(Color.sonexMilk)
                        Text([venue.type.displayName, venue.visibleAddress].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk.opacity(0.75))
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)

                if let problem = venueProblem(venue) {
                    inlineHint(problem)
                }
                if preselectedPost == nil {
                    Button("Choose a different venue") {
                        self.venue = nil
                        submitError = nil
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sonexAccent)
                    .frame(minHeight: 44)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Search record stores, listening spaces and bars", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($focusedField, equals: .search)
                    .sonexFieldStyle()
                if isSearching {
                    ProgressView().tint(Color.sonexAccent).frame(maxWidth: .infinity)
                } else if searchResults.isEmpty {
                    Text(searchText.isEmpty ? "No unclaimed venues found." : "No unclaimed venues match.")
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.75))
                } else {
                    ForEach(searchResults) { result in
                        Button {
                            venue = result
                            submitError = nil
                            focusedField = nil
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: result.type.icon)
                                    .foregroundStyle(result.type.color)
                                    .frame(width: 24)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.title ?? result.type.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color.sonexMilk)
                                    Text(result.type.displayName)
                                        .font(.caption)
                                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(Color.sonexMilk.opacity(0.5))
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            // Debounced search; an empty query lists venues A–Z.
            .task(id: searchText) {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                await search()
            }
        }
    }

    private var claimsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(myClaims) { claim in
                HStack(spacing: 10) {
                    Text(claim.venue?.title ?? claim.venue?.type?.displayName ?? "Venue")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk)
                    Spacer(minLength: 8)
                    Text(claim.status.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(statusColor(claim.status))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(statusColor(claim.status).opacity(0.15), in: Capsule())
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: - Pieces

    private func labeledField<Input: View>(_ label: String, @ViewBuilder input: () -> Input) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.sonexMilk)
            input()
        }
    }

    private func inlineHint(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Color.sonexWarning)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func statusColor(_ status: BusinessClaim.Status) -> Color {
        switch status {
        case .pending:  return .sonexWarning
        case .approved: return .sonexAccent
        case .denied:   return .sonexError
        }
    }

    /// Why this venue can't be claimed, if we can tell before asking.
    private func venueProblem(_ post: DiscoverPost) -> String? {
        if !SonexDBManager.claimableVenueTypes.contains(post.type) {
            return "Only record stores, listening spaces and dancing bars can be claimed."
        }
        if post.claimedBy != nil { return "This venue has already been claimed." }
        if myClaims.contains(where: { $0.postId == post.id && $0.status == .pending }) {
            return "Your claim on this venue is waiting for review."
        }
        return nil
    }

    private var canSubmit: Bool {
        guard let venue, venueProblem(venue) == nil else { return false }
        return BusinessClaimInput.isValidPhone(businessPhone)
            && BusinessClaimInput.isValidFullName(fullName)
            && !isSubmitting
    }

    // MARK: - Data

    private func loadUser() async {
        currentUser = try? await db.fetchCurrentUser()
        isLoadingUser = false
    }

    private func loadClaims() async {
        // The list is a convenience; a failed load leaves it hidden.
        myClaims = (try? await db.fetchMyBusinessClaims()) ?? myClaims
    }

    private func search() async {
        isSearching = true
        defer { isSearching = false }
        do {
            searchResults = try await db.searchClaimableVenues(matching: searchText)
        } catch {
            searchResults = []
            submitError = error.localizedDescription
        }
    }

    private func submit() async {
        guard canSubmit, let venue else { return }
        focusedField = nil
        isSubmitting = true
        submitError = nil
        didSubmit = false
        defer { isSubmitting = false }
        do {
            try await db.submitBusinessClaim(
                postId: venue.id,
                businessPhone: businessPhone.trimmingCharacters(in: .whitespacesAndNewlines),
                fullName: fullName.trimmingCharacters(in: .whitespacesAndNewlines))
            didSubmit = true
            businessPhone = ""
            fullName = ""
            if preselectedPost == nil { self.venue = nil }
            await loadClaims()
        } catch {
            // The server's message says what's wrong (already claimed, limits…).
            submitError = Self.serverMessage(error)
        }
    }

    /// The Postgres exception text when there is one, made into a sentence.
    private static func serverMessage(_ error: Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        guard let first = text.first else { return "Couldn't send the claim. Try again." }
        let sentence = first.uppercased() + text.dropFirst()
        return sentence.hasSuffix(".") ? sentence : sentence + "."
    }
}
