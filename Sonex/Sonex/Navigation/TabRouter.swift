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
    ///
    /// BUG-58: each token belongs to a tab and hides the dock only there. All
    /// tabs stay alive, so a crate left open on Crates would otherwise hide the
    /// dock on every tab a push or link switches to.
    private var dockHiders: [UUID: SonexTab] = [:]

    var isDockHidden: Bool { dockHiders.values.contains(selectedTab) }

    func navigate(to tab: SonexTab) {
        selectedTab = tab
    }

    func hideDock(for token: UUID, on tab: SonexTab?) {
        guard dockHiders[token] == nil else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            dockHiders[token] = tab ?? selectedTab
        }
    }

    func releaseDock(for token: UUID) {
        guard dockHiders[token] != nil else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            dockHiders[token] = nil
        }
    }
}

// MARK: - .hidesDock()

private struct HidesDockModifier: ViewModifier {
    @Environment(TabRouter.self) private var router
    @Environment(\.hostTab) private var hostTab
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { router.hideDock(for: token, on: hostTab) }
            .onDisappear { router.releaseDock(for: token) }
    }
}

extension EnvironmentValues {
    /// The tab a screen lives in (set by TabContentRouter); nil outside the tabs.
    @Entry var hostTab: SonexTab?
}

extension View {
    /// Hides the floating dock while this view is on screen.
    func hidesDock() -> some View { modifier(HidesDockModifier()) }
}
