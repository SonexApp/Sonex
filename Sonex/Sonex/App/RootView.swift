//
//  RootView.swift
//  Sonex
//
//  Created by Ricardo Payares on 3/31/26.
//

import SwiftUI
import SonexShared

struct RootView: View {
    @Environment(TabRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var dbManager = SonexDBManager.shared
    @State private var backgroundNFCManager = BackgroundNFCManager.shared
    @State private var showingAlbumDetails = false
    @State private var detailsVinyl: VinylEntry?
    @State private var isAppActive = true
    @State private var showingTermsAcceptance = false
    /// SNX-87: shown when a tapped tag has no record yet.
    @State private var tagNotice: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            TabContentRouter()
                .ignoresSafeArea()

            if !router.isDockHidden {
                SonexDock()
                    .padding(.bottom, 8)
                    .transition(
                        .move(edge: .bottom)
                        .combined(with: .opacity)
                    )
            }
        }
        .animation(
            .spring(response: 0.3, dampingFraction: 0.8),
            value: router.isDockHidden
        )
        .sheet(isPresented: $showingAlbumDetails) {
            if let vinyl = detailsVinyl {
                AlbumDetailsView(vinyl: vinyl)
            }
        }
        // Tag links (https://sonex-app.com/tag/… and old sonex:// ones) are
        // taken by the app-level handler (SonexApp) and arrive through
        // `lastBackgroundTagHash` below, so they're handled once (BUG-24).
        // Profile-code links (/u/<token>) open a Quick Swap (SNX-83).
        .onOpenURL { url in
            if let token = ReceiveCodeLink.token(from: url.absoluteString) {
                QuickSwapLinks.shared.pendingToken = token
                router.navigate(to: .exchange)
            }
        }
        .alert("Spin Tag", isPresented: Binding(get: { tagNotice != nil }, set: { if !$0 { tagNotice = nil } })) {
            Button("OK", role: .cancel) { tagNotice = nil }
        } message: {
            Text(tagNotice ?? "")
        }
        .onReceive(backgroundNFCManager.$lastBackgroundTagHash) { tagHash in
            guard tagHash != nil, let pending = backgroundNFCManager.consumePendingTag() else { return }
            lookupAndShowAlbum(for: pending)
        }
        .task {
            showingTermsAcceptance = await dbManager.needsTermsAcceptance()
            await PushNotifications.shared.enable()
            await LiveUpdates.shared.start() // OPS-01: one live channel per session
            await UnreadExchanges.shared.load()
        }
        .onChange(of: scenePhase) { _, phase in
            LiveUpdates.shared.handle(phase)
            if phase == .active { UnreadExchanges.shared.refresh() }
        }
        // SNX-69: any exchange or message change can change the unread counts.
        .onReceive(NotificationCenter.default.publisher(for: .liveUserChange)) { note in
            guard let change = note.object as? LiveChange, change.table != .friendships else { return }
            UnreadExchanges.shared.refresh()
        }
        .fullScreenCover(isPresented: $showingTermsAcceptance) {
            TermsAcceptanceView { showingTermsAcceptance = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pushNavigation)) { _ in
            if let tab = PushNotifications.shared.pendingDestination {
                router.navigate(to: tab)
                PushNotifications.shared.pendingDestination = nil
            }
        }
        .onChange(of: dbManager.isAuthenticated) { _, isAuthenticated in
            if !isAuthenticated {
                Task { await LiveUpdates.shared.stop() }
                UnreadExchanges.shared.reset()
                router.navigate(to: .collection)
            }
        }
        .onChange(of: showingAlbumDetails) { _, isShowing in
            print("🔄 Album details sheet state changed: \(isShowing)")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            isAppActive = true
            print("🟢 App became active")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            isAppActive = false
            print("🟡  App will resign active")
        }
    }

    // MARK: - Spin Tag links

    private func lookupAndShowAlbum(for tagHash: String) {
        print("🔍 Looking up vinyl for NFC tag: \(tagHash)")
        
        Task {
            do {
                // Look up the vinyl entry by NFC tag hash
                let vinyl = try await dbManager.checkNFCTagRegistration(tagHash: tagHash)
                
                await MainActor.run {
                    if let vinyl = vinyl {
                        print("✅ Found vinyl: \(vinyl.title) by \(vinyl.artist)")
                        print("📱 Current app state - Active: \(isAppActive), Sheet showing: \(showingAlbumDetails)")
                        
                        // Ensure clean state before showing new details
                        if showingAlbumDetails {
                            showingAlbumDetails = false
                            print("🔄 Dismissing existing sheet first")
                        }
                        
                        // Set the vinyl data
                        detailsVinyl = vinyl
                        
                        // Use a slight delay to ensure UI state is clean, especially when app is launching
                        let delay = isAppActive ? 0.1 : 0.5
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                            print("🎵 Presenting album details for: \(vinyl.title)")
                            showingAlbumDetails = true
                        }
                    } else {
                        // SNX-87: an unlinked (e.g. pre-encoded) tag.
                        tagNotice = "This Spin Tag isn't linked to a record yet. To link it to one of yours, open the record and tap Add Tag."
                    }
                }
            } catch {
                print("❌ Error looking up vinyl: \(error.localizedDescription)")
                await MainActor.run {
                    tagNotice = "Couldn't open this Spin Tag: \(error.localizedDescription)"
                }
            }
        }
    }
}
