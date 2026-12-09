//
//  TabOnboarding.swift
//  Sonex
//
//  SNX-96: shows a tab's tour the first time that tab is selected. Attached
//  once in TabContentRouter, so the tab screens themselves don't change.
//

import SwiftUI
import UIKit
import SonexShared

enum OnboardingStorage {
    /// `@AppStorage` key: the tabs whose tour has been seen (see OnboardingSeenTabs).
    /// Settings → "Show tips again" clears it.
    static let seenTabsKey = "onboarding.seenTabs"
}

private struct TabOnboardingModifier: ViewModifier {
    @Environment(TabRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(OnboardingStorage.seenTabsKey) private var seenTabs = ""
    @State private var tourTab: SonexTab?

    private struct Trigger: Equatable {
        let tab: SonexTab
        let seen: String
        let isActive: Bool
    }

    func body(content: Content) -> some View {
        content
            .task(id: Trigger(tab: router.selectedTab, seen: seenTabs, isActive: scenePhase == .active)) {
                await considerTour()
            }
            .fullScreenCover(item: $tourTab) { tab in
                OnboardingTourView(tab: tab) { finish(tab) }
            }
    }

    private func considerTour() async {
        let tab = router.selectedTab
        guard scenePhase == .active, tourTab == nil,
              !OnboardingSeenTabs(stored: seenTabs).hasSeen(tab) else { return }
        // Let the tab settle first, and let any sheet a link, push or tag
        // opens appear, so the tour never fights it.
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled else { return }
        // Not until the profile exists and the Terms are accepted.
        guard let me = try? await SonexDBManager.shared.fetchCurrentUser(),
              me.termsVersion == SonexLinks.termsVersion,
              !Task.isCancelled, router.selectedTab == tab,
              !Self.isPresentingOverApp else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = reduceMotion
        withTransaction(transaction) { tourTab = tab }
    }

    private func finish(_ tab: SonexTab) {
        var seen = OnboardingSeenTabs(stored: seenTabs)
        seen.markSeen(tab)
        seenTabs = seen.stored
        var transaction = Transaction()
        transaction.disablesAnimations = reduceMotion
        withTransaction(transaction) { tourTab = nil }
    }

    /// Whether a sheet, cover or alert is already up (any screen's, not only
    /// ones this view knows about), in which case the tour waits for the
    /// next visit instead of stacking on top.
    @MainActor
    private static var isPresentingOverApp: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController?
            .presentedViewController != nil
    }
}

extension View {
    /// SNX-96: first-visit tour for whichever tab is selected.
    func tabOnboarding() -> some View { modifier(TabOnboardingModifier()) }
}
