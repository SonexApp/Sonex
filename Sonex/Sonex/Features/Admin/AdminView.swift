//
//  AdminView.swift
//  Sonex
//
//  SNX-106: the Sonex team's moderation screen, reached from Settings →
//  Admin (shown only to `is_admin` profiles; the server checks every call).
//  Reports, business claims, and Signature membership.
//

import SwiftUI
import SonexShared

struct AdminView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case reports = "Reports", claims = "Claims", signature = "Signature"
        var id: String { rawValue }
    }

    @State private var section: Section = .reports

    var body: some View {
        ZStack {
            SonexBackdrop()
            VStack(spacing: 0) {
                Picker("Section", selection: $section) {
                    ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                switch section {
                case .reports:   AdminReportsSection()
                case .claims:    AdminClaimsSection()
                case .signature: AdminSignatureSection()
                }
            }
        }
        .navigationTitle("Admin")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Shared pieces

/// A destructive or deciding action waiting for the admin's confirmation.
private struct PendingAdminAction: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let button: String
    var isDestructive = true
    let run: () async throws -> Void
}

private extension View {
    /// Confirms `pending`, then runs it with `busy` set and calls `done` (or shows the error).
    func adminConfirmation(_ pending: Binding<PendingAdminAction?>,
                           busy: Binding<Bool>,
                           errorMessage: Binding<String?>,
                           done: @escaping () async -> Void) -> some View {
        confirmationDialog(pending.wrappedValue?.title ?? "",
                           isPresented: Binding(get: { pending.wrappedValue != nil },
                                                set: { if !$0 { pending.wrappedValue = nil } }),
                           titleVisibility: .visible,
                           presenting: pending.wrappedValue) { action in
            Button(action.button, role: action.isDestructive ? .destructive : nil) {
                Task {
                    busy.wrappedValue = true
                    defer { busy.wrappedValue = false }
                    do {
                        try await action.run()
                        await done()
                    } catch {
                        errorMessage.wrappedValue = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
        .errorAlert(errorMessage, title: "Admin action failed")
    }
}

private func ageText(_ date: Date?) -> String {
    guard let date else { return "" }
    return date.formatted(.relative(presentation: .named))
}

/// Shown over a section while a list loads or an action runs.
private struct AdminBusyOverlay: View {
    let isBusy: Bool
    var body: some View {
        if isBusy {
            ProgressView()
                .tint(Color.sonexMilk)
                .padding(20)
                .background(Color.sonexSurface, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Working")
        }
    }
}

private struct AdminEmptyText: View {
    let text: String
    var body: some View {
        Text(text)
            .foregroundStyle(Color.sonexMilk.opacity(0.75))
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
    }
}

private struct AdminGroupHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(.caption.weight(.bold))
            .tracking(1.2)
            .foregroundStyle(Color.sonexMilk.opacity(0.75))
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct AdminButton: View {
    let title: String
    var tint: Color = .sonexAccent
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(tint)
            .frame(minHeight: 44)
    }
}

// MARK: - Reports

/// All open reports on one post, user or message.
private struct ReportedTarget: Identifiable {
    let reports: [AdminReport]
    var id: String { "\(first.targetType)-\(first.targetId)" }
    var first: AdminReport { reports[0] }
}

private struct AdminReportsSection: View {
    @State private var targets: [ReportedTarget] = []
    @State private var hasLoaded = false
    @State private var isBusy = false
    @State private var pending: PendingAdminAction?
    @State private var errorMessage: String?
    private let db = SonexDBManager.shared

    private static let groups: [(ReportTarget, String)] = [(.post, "Posts"), (.user, "Users"), (.message, "Messages")]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if hasLoaded && targets.isEmpty {
                    AdminEmptyText(text: "No open reports.")
                }
                ForEach(Self.groups, id: \.0) { type, title in
                    let group = targets.filter { $0.first.target == type }
                    if !group.isEmpty {
                        AdminGroupHeader(title: title)
                        ForEach(group) { card(for: $0) }
                    }
                }
            }
            .padding(16)
        }
        .overlay { AdminBusyOverlay(isBusy: isBusy || !hasLoaded) }
        .disabled(isBusy)
        .refreshable { await load() }
        .task { if !hasLoaded { await load() } }
        .adminConfirmation($pending, busy: $isBusy, errorMessage: $errorMessage) { await load() }
    }

    private func load() async {
        defer { hasLoaded = true }
        do {
            let reports = try await db.adminReports()
            // One card per target, oldest report first (the RPC's order).
            var order: [String] = []
            var byTarget: [String: [AdminReport]] = [:]
            for report in reports {
                let key = "\(report.targetType)-\(report.targetId)"
                if byTarget[key] == nil { order.append(key) }
                byTarget[key, default: []].append(report)
            }
            targets = order.compactMap { byTarget[$0].map(ReportedTarget.init) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func targetLabel(_ report: AdminReport) -> String {
        switch report.target {
        case .user:    return "@\(report.targetSummary ?? "deleted user")"
        case .post:    return report.targetSummary ?? "Deleted post"
        case .message: return report.targetSummary.map { "“\($0)”" } ?? "Deleted message"
        case nil:      return report.targetSummary ?? report.targetType
        }
    }

    private func card(for target: ReportedTarget) -> some View {
        let first = target.first
        let count = first.reportCount
        return SonexCard(title: first.targetType, tint: .sonexWarning,
                         trailing: "\(count) open report\(count == 1 ? "" : "s")") {
            Text(targetLabel(first))
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)
                .lineLimit(4)
            ForEach(target.reports) { report in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(report.reasonLabel) · @\(report.reporter) · \(ageText(report.createdDate))")
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexMilk.opacity(0.85))
                    if let details = report.details, !details.isEmpty {
                        Text(details)
                            .font(.footnote)
                            .foregroundStyle(Color.sonexMilk.opacity(0.72))
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if let userId = first.targetUserId {
                NavigationLink {
                    UserDetailsView(userId: userId)
                } label: {
                    Label(first.target == .user ? "Open profile"
                          : first.target == .post ? "Open author's profile" : "Open sender's profile",
                          systemImage: "person.crop.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.sonexAccent)
                        .frame(minHeight: 44)
                }
            }
            actions(for: target)
        }
    }

    private func actions(for target: ReportedTarget) -> some View {
        let first = target.first
        let name = targetLabel(first)
        return ViewThatFits(in: .horizontal) {
            HStack { actionButtons(first, name: name) }
            VStack(alignment: .leading) { actionButtons(first, name: name) }
        }
    }

    @ViewBuilder
    private func actionButtons(_ report: AdminReport, name: String) -> some View {
        AdminButton(title: "Dismiss", tint: .sonexMilk) {
            pending = PendingAdminAction(
                title: "Dismiss \(report.reportCount == 1 ? "this report" : "these reports")?",
                message: "Closes every open report on \(name) without action.",
                button: "Dismiss", isDestructive: false) {
                    try await SonexDBManager.shared.adminResolveReport(id: report.id, dismissed: true)
                }
        }
        if report.target == .post, report.targetSummary != nil {
            AdminButton(title: "Delete post", tint: .sonexError) {
                pending = PendingAdminAction(
                    title: "Delete \(name)?",
                    message: "The post \(name) is removed for everyone and its reports are closed. This can't be undone.",
                    button: "Delete Post") {
                        try await SonexDBManager.shared.adminDeletePost(id: report.targetId)
                    }
            }
        }
        if let userId = report.targetUserId {
            AdminButton(title: "Delete account", tint: .sonexError) {
                let who = report.target == .user ? name : "the \(report.target == .post ? "author" : "sender") of \(name)"
                pending = PendingAdminAction(
                    title: "Delete \(who)'s account?",
                    message: "Deletes \(who)'s profile, records, posts, messages and sign-in. This can't be undone.",
                    button: "Delete Account") {
                        let db = SonexDBManager.shared
                        try await db.adminDeleteUser(id: userId)
                        // A user report is closed by the deletion; a post or
                        // message report may still be open, so close it too.
                        try? await db.adminResolveReport(id: report.id, dismissed: false)
                    }
            }
        }
    }
}

// MARK: - Business claims

private struct AdminClaimsSection: View {
    @State private var claims: [AdminClaim] = []
    @State private var hasLoaded = false
    @State private var isBusy = false
    @State private var pending: PendingAdminAction?
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if hasLoaded && claims.isEmpty {
                    AdminEmptyText(text: "No pending claims.")
                }
                ForEach(claims) { card(for: $0) }
            }
            .padding(16)
        }
        .overlay { AdminBusyOverlay(isBusy: isBusy || !hasLoaded) }
        .disabled(isBusy)
        .refreshable { await load() }
        .task { if !hasLoaded { await load() } }
        .adminConfirmation($pending, busy: $isBusy, errorMessage: $errorMessage) { await load() }
    }

    private func load() async {
        defer { hasLoaded = true }
        do { claims = try await SonexDBManager.shared.adminPendingClaims() } catch { errorMessage = error.localizedDescription }
    }

    /// `tel:` link with only the dialable characters.
    private func phoneURL(_ phone: String) -> URL? {
        let dialable = phone.filter { $0.isNumber || $0 == "+" }
        return dialable.isEmpty ? nil : URL(string: "tel:\(dialable)")
    }

    private func card(for claim: AdminClaim) -> some View {
        let venue = claim.venueTitle ?? "this venue"
        return SonexCard(title: "Venue claim", trailing: ageText(claim.createdDate)) {
            Text(venue)
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)
            if let address = claim.venueAddress {
                Text(address).font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.7))
            }
            NavigationLink {
                UserDetailsView(userId: claim.claimantId)
            } label: {
                Text("@\(claim.claimantUsername)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sonexAccent)
                    .frame(minHeight: 44)
            }
            .accessibilityHint("Opens the claimant's profile")
            Text(claim.fullName)
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.85))
            if let url = phoneURL(claim.businessPhone) {
                Link(destination: url) {
                    Label(claim.businessPhone, systemImage: "phone.fill")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                }
                .tint(Color.sonexAccent)
                .accessibilityLabel("Call \(claim.businessPhone)")
            } else {
                Text(claim.businessPhone).font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.85))
            }
            HStack {
                AdminButton(title: "Approve") {
                    pending = PendingAdminAction(
                        title: "Approve @\(claim.claimantUsername)'s claim?",
                        message: "@\(claim.claimantUsername) becomes the business for \(venue). Other pending claims on it are denied.",
                        button: "Approve", isDestructive: false) {
                            try await SonexDBManager.shared.adminReviewClaim(id: claim.id, approve: true)
                        }
                }
                AdminButton(title: "Deny", tint: .sonexError) {
                    pending = PendingAdminAction(
                        title: "Deny @\(claim.claimantUsername)'s claim?",
                        message: "The claim on \(venue) is closed. This can't be undone; they can file a new one.",
                        button: "Deny") {
                            try await SonexDBManager.shared.adminReviewClaim(id: claim.id, approve: false)
                        }
                }
            }
        }
    }
}

// MARK: - Signature

private struct AdminSignatureSection: View {
    @State private var query = ""
    @State private var users: [SonexUser] = []
    @State private var isSearching = false
    @State private var isBusy = false
    @State private var pending: PendingAdminAction?
    @State private var errorMessage: String?

    var body: some View {
        List {
            TextField("Search usernames", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { Task { await search() } }
                .frame(minHeight: 44)
                .listRowBackground(Color.sonexInputBackground)
            if isSearching {
                ProgressView().tint(Color.sonexMilk).listRowBackground(Color.clear)
            } else if users.isEmpty && UsernameSearch.likePattern(for: query) != nil {
                Text("No users found.")
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    .listRowBackground(Color.clear)
            }
            ForEach(users) { user in
                row(for: user).listRowBackground(Color.sonexSurface)
            }
        }
        .scrollContentBackground(.hidden)
        .overlay { AdminBusyOverlay(isBusy: isBusy) }
        .disabled(isBusy)
        .refreshable { await search() }
        // Search as the admin types, after a short pause.
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await search()
        }
        .adminConfirmation($pending, busy: $isBusy, errorMessage: $errorMessage) { await search() }
    }

    private func search() async {
        guard UsernameSearch.likePattern(for: query) != nil else { users = []; return }
        isSearching = users.isEmpty
        defer { isSearching = false }
        do { users = try await SonexDBManager.shared.adminSearchUsers(query) } catch { errorMessage = error.localizedDescription }
    }

    private func row(for user: SonexUser) -> some View {
        let on = !user.isSignature
        return HStack(spacing: 12) {
            NavigationLink {
                UserDetailsView(userId: user.id)
            } label: {
                HStack(spacing: 12) {
                    AvatarView(user: user, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(user.displayName ?? user.username).foregroundStyle(Color.sonexMilk)
                        Text("@\(user.username)").font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.7))
                        if user.isSignature { SignaturePill() }
                    }
                }
            }
            Spacer()
            AdminButton(title: on ? "Make Signature" : "Remove Signature", tint: on ? .sonexAccent : .sonexError) {
                pending = PendingAdminAction(
                    title: on ? "Make @\(user.username) a Signature member?" : "Remove @\(user.username)'s Signature?",
                    message: on ? "They get the Signature badge and Signature features."
                                : "They lose the Signature badge and Signature features.",
                    button: on ? "Make Signature" : "Remove Signature",
                    isDestructive: !on) {
                        try await SonexDBManager.shared.adminSetSignature(userId: user.id, on: on)
                    }
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }
}
