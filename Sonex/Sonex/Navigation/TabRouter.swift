//
//  TabRouter.swift
//  Sonex
//
//  Created by Ricardo Payares on 3/31/26.
//
import SonexShared
import SwiftUI

@Observable
final class TabRouter {
    var selectedTab: SonexTab = .collection

    /// Screens currently asking for the dock to be hidden. A set of tokens
    /// instead of one flag, so closing a screen stacked on another (Album
    /// Details over a crate) doesn't bring the dock back while the screen
    /// underneath still wants it hidden (owner report, Nov 21).
    private var dockHiders: Set<UUID> = []

    var isDockHidden: Bool { !dockHiders.isEmpty }

    func navigate(to tab: SonexTab) {
        selectedTab = tab
    }

    func hideDock(for token: UUID) {
        guard !dockHiders.contains(token) else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            _ = dockHiders.insert(token)
        }
    }

    func releaseDock(for token: UUID) {
        guard dockHiders.contains(token) else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            _ = dockHiders.remove(token)
        }
    }
}

// MARK: - .hidesDock()

private struct HidesDockModifier: ViewModifier {
    @Environment(TabRouter.self) private var router
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { router.hideDock(for: token) }
            .onDisappear { router.releaseDock(for: token) }
    }
}

extension View {
    /// Hides the floating dock while this view is on screen.
    func hidesDock() -> some View { modifier(HidesDockModifier()) }
}
