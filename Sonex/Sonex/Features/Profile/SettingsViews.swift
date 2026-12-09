//
//  SettingsViews.swift
//  Sonex
//
//  Settings: the sign-in email (read-only), legal links and support (REQ-26 / REQ-27), blocked users
//  (SNX-29), tips (SNX-96), Admin for the Sonex team (SNX-106), sign out, and account deletion (SNX-31).
//

import SwiftUI
import SonexShared

struct SettingsMenuView: View {
    let onSignOut: () -> Void

    @Environment(\.openURL) private var openURL
    /// SNX-106: shows the Admin row; the server checks `is_admin` on every admin call.
    @State private var isAdmin = false
    /// SNX-96: which tab tours have been seen (reset by "Show tips again").
    @AppStorage(OnboardingStorage.seenTabsKey) private var seenTabs = ""
    @State private var showingTipsReset = false

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                ScrollView {
                    VStack(spacing: 12) {
                        if let email = SonexDBManager.shared.userEmail {
                            accountEmail(email)
                        }
                        SettingsRow(icon: "doc.text.fill", title: "Terms of Service", tint: .sonexAccent, external: true) {
                            openURL(SonexLinks.termsURL)
                        }
                        SettingsRow(icon: "hand.raised.fill", title: "Privacy Policy", tint: .sonexAccent, external: true) {
                            openURL(SonexLinks.privacyURL)
                        }
                        SettingsRow(icon: "envelope.fill", title: "Contact Support", tint: .sonexAccent, external: true) {
                            openURL(SonexLinks.supportMailURL)
                        }
                        NavigationLink {
                            BlockedUsersView()
                        } label: {
                            SettingsRowLabel(icon: "nosign", title: "Blocked Users", tint: Color.sonexWarning, external: false)
                        }
                        SettingsRow(icon: "lightbulb.fill", title: "Show tips again", tint: .sonexAccent, external: false) {
                            seenTabs = ""
                            showingTipsReset = true
                        }
                        if isAdmin {
                            NavigationLink {
                                AdminView()
                            } label: {
                                SettingsRowLabel(icon: "shield.lefthalf.filled", title: "Admin", tint: .sonexInfo, external: false)
                            }
                        }

                        Divider().background(Color.sonexMilk.opacity(0.1)).padding(.vertical, 8)

                        SettingsRow(icon: "rectangle.portrait.and.arrow.right", title: "Sign Out", tint: Color.sonexWarning, external: false,
                                    action: onSignOut)
                        NavigationLink {
                            DeleteAccountView()
                        } label: {
                            SettingsRowLabel(icon: "trash.fill", title: "Delete Account", tint: Color.sonexError, external: false)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .task { isAdmin = (try? await SonexDBManager.shared.fetchCurrentUser())?.isAdminUser ?? false }
            .alert("Tips are back", isPresented: $showingTipsReset) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Each tab shows its tips again the next time you open it.")
            }
        }
    }

    /// The sign-in email, read-only (owner, Dec 1: moved here from the profile,
    /// where other people could see it over your shoulder). It can't be changed
    /// in the app.
    private func accountEmail(_ email: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SIGNED IN AS")
                .font(.caption.weight(.bold))
                .tracking(1.1)
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
            HStack(spacing: 10) {
                Image(systemName: "envelope")
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                    .frame(width: 24)
                Text(email)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.sonexMilk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                Image(systemName: "lock.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.sonexMilk.opacity(0.4))
            }
            Text("Your sign-in email can't be changed.")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sonexSurface.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.sonexMilk.opacity(0.08)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Signed in as \(email). Can't be changed.")
        .padding(.bottom, 8)
    }
}

private struct SettingsRow: View {
    let icon: String
    let title: String
    let tint: Color
    let external: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRowLabel(icon: icon, title: title, tint: tint, external: external)
        }
    }
}

private struct SettingsRowLabel: View {
    let icon: String
    let title: String
    let tint: Color
    let external: Bool

    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 24)
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.sonexMilk)
            Spacer()
            Image(systemName: external ? "arrow.up.right" : "chevron.right")
                .font(.system(size: 14))
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
        }
        .padding(16)
        .background(Color.sonexSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
    }
}

// MARK: - Blocked users (SNX-29)

struct BlockedUsersView: View {
    @State private var users: [SonexUser] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    private let db = SonexDBManager.shared

    var body: some View {
        ZStack {
            SonexBackdrop()
            if isLoading {
                ProgressView().tint(Color.sonexMilk)
            } else if users.isEmpty {
                ContentUnavailableView("No blocked users", systemImage: "nosign",
                                       description: Text("People you block can't follow you, message you or make offers, and you won't see each other's posts."))
                    .foregroundStyle(Color.sonexMilk)
            } else {
                List(users) { user in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.displayName ?? user.username).foregroundStyle(Color.sonexMilk)
                            Text("@\(user.username)").font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6))
                        }
                        Spacer()
                        Button("Unblock") { Task { await unblock(user) } }
                            .buttonStyle(.bordered)
                            .tint(Color.sonexAccent)
                    }
                    .listRowBackground(Color.sonexSurface)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("Blocked Users")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .errorAlert($errorMessage)
    }

    private func load() async {
        defer { isLoading = false }
        do { users = try await db.fetchBlockedUsers() } catch { errorMessage = error.localizedDescription }
    }

    private func unblock(_ user: SonexUser) async {
        do {
            try await db.unblockUser(userId: user.id)
            users.removeAll { $0.id == user.id }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Delete account (SNX-31)

struct DeleteAccountView: View {
    @State private var confirmation = ""
    @State private var isDeleting = false
    @State private var errorMessage: String?
    private let db = SonexDBManager.shared

    private var isConfirmed: Bool {
        confirmation.trimmingCharacters(in: .whitespaces).uppercased() == "DELETE"
    }

    var body: some View {
        ZStack {
            SonexBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Delete your account")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk)

                    Text("This permanently deletes, and can't be undone:")
                        .foregroundStyle(Color.sonexMilk.opacity(0.8))
                    VStack(alignment: .leading, spacing: 8) {
                        bullet("Your profile, records, crates and wishlist")
                        bullet("Your Discover posts and RSVPs")
                        bullet("Your follows, messages and open offers")
                        bullet("Photos you uploaded, and your sign-in")
                    }
                    Text("Completed exchanges stay in the other person's history, without your name.")
                        .font(.footnote)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))

                    Text("Type DELETE to confirm")
                        .font(.headline)
                        .foregroundStyle(Color.sonexMilk)
                        .padding(.top, 8)
                    TextField("DELETE", text: $confirmation)
                        .sonexFieldStyle()
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()

                    Button(role: .destructive) {
                        Task { await delete() }
                    } label: {
                        Group {
                            if isDeleting { ProgressView().tint(Color.sonexMilk) } else { Text("Delete My Account") }
                        }
                        .font(.headline)
                        .foregroundStyle(Color.sonexMilk)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(isConfirmed ? Color.sonexError : Color.sonexError.opacity(0.35),
                                    in: RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(!isConfirmed || isDeleting)
                }
                .padding(24)
            }
        }
        .navigationTitle("Delete Account")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(isDeleting)
        .errorAlert($errorMessage, title: "Couldn't delete account")
    }

    private func bullet(_ text: String) -> some View {
        Label(text, systemImage: "minus").foregroundStyle(Color.sonexMilk.opacity(0.85)).font(.subheadline)
    }

    private func delete() async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            // On success the session ends and the app returns to sign-in.
            try await db.deleteAccount()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
