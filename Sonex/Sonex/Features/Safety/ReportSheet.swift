//
//  ReportSheet.swift
//  Sonex
//
//  SNX-29 (REQ-26, App Review 1.2): report a post, a profile or a message.
//  Reports are private and go to the Sonex team's moderation queue.
//

import SwiftUI
import SonexShared

struct ReportSheet: View {
    let target: ReportTarget
    let targetId: String
    /// e.g. "@jasmine" or the post title, shown in the header.
    let subject: String

    @Environment(\.dismiss) private var dismiss
    @State private var reason: ReportReason?
    @State private var details = ""
    @State private var isSending = false
    @State private var didSend = false
    @State private var errorMessage: String?
    private let db = SonexDBManager.shared

    private var noun: String {
        switch target {
        case .post: return "post"
        case .user: return "profile"
        case .message: return "message"
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                if didSend {
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 44)).foregroundStyle(Color.sonexAccent)
                        Text("Thanks for letting us know").font(.title3.weight(.semibold)).foregroundStyle(Color.sonexMilk)
                        Text("The Sonex team reviews reports within 24 hours. The person you reported isn't told who reported them.")
                            .multilineTextAlignment(.center).foregroundStyle(Color.sonexMilk.opacity(0.75))
                        Button("Done") { dismiss() }.buttonStyle(.borderedProminent).tint(Color.sonexAccent)
                    }
                    .padding(32)
                } else {
                    Form {
                        Section {
                            ForEach(ReportReason.userFacing) { option in
                                Button {
                                    reason = option
                                } label: {
                                    HStack {
                                        Text(option.label).foregroundStyle(Color.sonexMilk)
                                        Spacer()
                                        if reason == option {
                                            Image(systemName: "checkmark").foregroundStyle(Color.sonexAccent)
                                        }
                                    }
                                }
                            }
                        } header: {
                            Text("Why are you reporting this \(noun)?")
                        }
                        Section("Details (optional)") {
                            TextField("Anything that helps us review it", text: $details, axis: .vertical)
                                .lineLimit(3...6)
                                .onChange(of: details) { _, new in
                                    if new.count > 500 { details = String(new.prefix(500)) }
                                }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Report \(subject)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !didSend {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") { Task { await send() } }
                            .disabled(reason == nil || isSending)
                    }
                }
            }
            .errorAlert($errorMessage, title: "Couldn't send report")
        }
    }

    private func send() async {
        guard let reason else { return }
        isSending = true
        defer { isSending = false }
        do {
            try await db.report(target, id: targetId, reason: reason, details: details)
            didSend = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Report + Block actions for another user's profile or exchange, with the
/// block confirmation. Attach to a toolbar.
struct UserSafetyMenu: View {
    let user: SonexUser
    /// Called after blocking (e.g. to leave the screen).
    var onBlocked: () -> Void = {}

    @State private var isBlocked = false
    @State private var showingReport = false
    @State private var showingBlockConfirmation = false
    @State private var errorMessage: String?
    private let db = SonexDBManager.shared

    var body: some View {
        Menu {
            Button {
                showingReport = true
            } label: {
                Label("Report @\(user.username)", systemImage: "exclamationmark.bubble")
            }
            if isBlocked {
                Button {
                    Task { await setBlocked(false) }
                } label: {
                    Label("Unblock", systemImage: "arrow.uturn.backward")
                }
            } else {
                Button(role: .destructive) {
                    showingBlockConfirmation = true
                } label: {
                    Label("Block @\(user.username)", systemImage: "nosign")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").foregroundStyle(Color.sonexMilk)
        }
        .accessibilityLabel("More options for @\(user.username)")
        .task { isBlocked = await db.hasBlocked(userId: user.id) }
        .sheet(isPresented: $showingReport) {
            ReportSheet(target: .user, targetId: user.id, subject: "@\(user.username)")
        }
        .confirmationDialog("Block @\(user.username)?", isPresented: $showingBlockConfirmation, titleVisibility: .visible) {
            Button("Block", role: .destructive) { Task { await setBlocked(true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll stop following each other, open offers between you close, and you won't see each other's posts. They aren't notified. You can unblock in Settings.")
        }
        .errorAlert($errorMessage)
    }

    private func setBlocked(_ block: Bool) async {
        do {
            if block {
                try await db.blockUser(userId: user.id)
                isBlocked = true
                onBlocked()
            } else {
                try await db.unblockUser(userId: user.id)
                isBlocked = false
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
