//
//  TabContentRouter.swift
//  Sonex
//
//  Created by Ricardo Payares on 3/31/26.
//

import SwiftUI
import SonexShared

struct TabContentRouter: View {

    @Environment(TabRouter.self) private var router

    var body: some View {
        ZStack {
            CollectionTabView()
                .navigationStackWrapper(title: "Your Crates")
                .environment(\.hostTab, .collection)
                .tabVisible(router.selectedTab == .collection)

            // In a navigation stack like the other tabs, so the "Tap" title
            // sits below the status bar (RootView ignores the safe area).
            ScanTabView()
                .navigationStackWrapper(title: "Tap")
                .environment(\.hostTab, .scan)
                .tabVisible(router.selectedTab == .scan)

            DiscoverTabView()
                .navigationStackWrapper(title: "Discover")
                .environment(\.hostTab, .discover)
                .tabVisible(router.selectedTab == .discover)

            ExchangeTabView()
                .navigationStackWrapper(title: "Exchange")
                .environment(\.hostTab, .exchange)
                .tabVisible(router.selectedTab == .exchange)

            ProfileTabView()
                .navigationStackWrapper(title: "Profile")
                .environment(\.hostTab, .profile)
                .tabVisible(router.selectedTab == .profile)
        }
        .tabOnboarding() // SNX-96: first-visit tour per tab
    }
}

// MARK: - View modifiers

private extension View {

    func navigationStackWrapper(title: String) -> some View {
        NavigationStack {
            self
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.large)
                .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .tint(Color(red: 255/255, green: 159/255, blue: 10/255))
    }

    func tabVisible(_ isVisible: Bool) -> some View {
        self
            .opacity(isVisible ? 1 : 0)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
    }
}
