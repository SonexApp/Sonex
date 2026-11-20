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
        // sonex:// links are taken by the app-level handler (SonexApp) and
        // arrive through `lastBackgroundTagHash` below, so they're handled once
        // (BUG-24). Only the https App Clip links come through here.
        .onOpenURL { url in
            if url.scheme != "sonex" { handleIncomingURL(url) }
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
        .onReceive(NotificationCenter.default.publisher(for: .backgroundNFCDetected)) { notification in
            print("📡 Received backgroundNFCDetected notification")
            handleBackgroundNFCDetection(notification)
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

    // MARK: - Deep link + App Clip URL handling
    //
    // Handles two URL schemes:
    // 1. App Clip experience URLs: https://sonex.app/tag/{nfcTagHash}
    // 2. NFC redirect URLs: sonex://album/{nfcTagHash}
    //
    // For NFC URLs, we look up the vinyl entry and show album details

    private func handleIncomingURL(_ url: URL) {
        print("🔗 Received URL: \(url)")
        
        // Handle sonex:// scheme (from NFC tags)
        if url.scheme == "sonex" {
            handleSonexURL(url)
            return
        }
        
        // Handle https://sonex.app URLs (App Clip experience)
        guard url.host == "sonex.app",
              url.pathComponents.count == 3,
              url.pathComponents[1] == "tag" else { return }

        let _ = url.pathComponents[2]
        router.navigate(to: .scan)
        // NFCManager picks up the hash and resolves it
        // without requiring a physical tap
        // nfcManager.resolveTagHash(tagHash)  ← wire up in Week 2
    }
    
    private func handleSonexURL(_ url: URL) {
        guard let nfcTagHash = SpinTag.tagId(from: url) else {
            print("❌ Invalid Sonex URL format: \(url)")
            return
        }
        lookupAndShowAlbum(for: nfcTagHash)
    }
    
    private func handleBackgroundNFCDetection(_ notification: Notification) {
        guard let userInfo = notification.userInfo else { 
            print("❌ No userInfo in background NFC notification")
            return 
        }
        
        print("📱 Handling background NFC detection")
        
        // Handle both direct tagHash and URL formats
        if let tagHash = userInfo["tagHash"] as? String {
            print("🏷️ Got tag hash directly: \(tagHash)")
            lookupAndShowAlbum(for: tagHash)
        } else if let url = userInfo["url"] as? URL {
            print("🔗 Got URL from background NFC: \(url)")
            handleIncomingURL(url)
        } else {
            print("❌ No valid data in background NFC notification")
        }
    }
    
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
                        print("❌ No vinyl found for NFC tag: \(tagHash)")
                        // Could show an error or redirect to scan tab
                        router.navigate(to: .scan)
                    }
                }
            } catch {
                print("❌ Error looking up vinyl: \(error.localizedDescription)")
                await MainActor.run {
                    // Fallback to scan tab
                    router.navigate(to: .scan)
                }
            }
        }
    }
    
    // MARK: - Debug Helper
    /// For testing background NFC detection manually
    private func testBackgroundNFCDetection(tagHash: String = "test-hash-123") {
        print("🧪 Testing background NFC detection with hash: \(tagHash)")
        
        // Simulate the notification that would be sent by BackgroundNFCManager
        NotificationCenter.default.post(
            name: .backgroundNFCDetected,
            object: nil,
            userInfo: ["tagHash": tagHash]
        )
    }
}
