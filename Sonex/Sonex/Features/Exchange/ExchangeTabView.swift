// ExchangeTabView.swift
// Sonex
//
// PRD §5.1 — Exchange tab: the current user's active exchanges (SNX-16).
// Live updates: re-fetches on `.liveUserChange` from the shared user channel
// (LiveUpdates.swift, OPS-01). Quick Swap FAB in the bottom-right corner.
// Alerts for new offers and messages come from server push (SNX-25, PushNotifications.swift).

import SwiftUI
import Supabase
import SonexShared

// MARK: - View Model

@MainActor
@Observable
final class ExchangeTabViewModel {
    private let db = SonexDBManager.shared

    // MARK: State
    var activeExchanges: [Exchange] = []

    // Counterparty user cache: exchange.id → SonexUser
    var counterpartyCache: [String: SonexUser] = [:]

    var isLoadingActive = false
    var errorMessage: String?

    var currentSonexUserId: String?

    // MARK: Load

    func loadActiveExchanges() async {
        isLoadingActive = true
        defer { isLoadingActive = false }
        do {
            if currentSonexUserId == nil {
                currentSonexUserId = try await db.getCurrentSonexUserId()
            }
            await db.sweepQuickSwaps() // SNX-83g: free lapsed holds first
            let exchanges = try await db.fetchActiveExchanges()
            activeExchanges = exchanges
            await hydrateCounterparties(for: exchanges)
        } catch is CancellationError {
            // Task was cancelled by SwiftUI before the fetch completed — not an
            // error worth surfacing. The next task firing will retry.
            print("⚠️ [ExchangeTabViewModel] fetchActiveExchanges cancelled")
        } catch {
            print("❌ [ExchangeTabViewModel] fetchActiveExchanges: \(error)")
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Realtime upsert helpers

    /// Called when a Realtime UPDATE/INSERT arrives for an active exchange.
    func upsertActive(_ exchange: Exchange) async {
        if let idx = activeExchanges.firstIndex(where: { $0.id == exchange.id }) {
            activeExchanges[idx] = exchange
        } else {
            activeExchanges.insert(exchange, at: 0)
        }
        // Ensure counterparty is cached
        await hydrateCounterparties(for: [exchange])
    }

    // MARK: Private helpers

    private func hydrateCounterparties(for exchanges: [Exchange]) async {
        guard let me = currentSonexUserId else { return }
        let uncached = exchanges.filter { counterpartyCache[$0.id] == nil }
        await withTaskGroup(of: (String, SonexUser?).self) { group in
            for exchange in uncached {
                guard let otherId = exchange.sellerId == me ? exchange.buyerId : exchange.sellerId else { continue }
                group.addTask {
                    let user = try? await self.db.fetchUserById(otherId)
                    return (exchange.id, user)
                }
            }
            for await (exchangeId, user) in group {
                if let user { counterpartyCache[exchangeId] = user }
            }
        }
    }
}

// MARK: - Root View

struct ExchangeTabView: View {
    private let unread = UnreadExchanges.shared
    @State private var vm = ExchangeTabViewModel()
    @State private var showingQuickSwap = false
    @State private var showingMyCode = false
    @State private var linkedToken: String?
    private let quickSwapLinks = QuickSwapLinks.shared
    @State private var navigationPath = NavigationPath()

    @Environment(TabRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    private let db = SonexDBManager.shared

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack {
                TabBackdrop(tab: .exchange)

                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        activeExchangesSection
                    }
                    .padding(.bottom, 16)
                }
                .refreshable {
                    await vm.loadActiveExchanges()
                }
                // The FAB sits in a safeAreaInset so it always clears the home
                // indicator. The dock itself lives above the safe area in RootView,
                // so we add an extra 90 pt to clear it.
                .safeAreaInset(edge: .bottom) {
                    Color.clear.frame(height: 90)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                // Quick Swap FAB — rendered in the overlay so it is never
                // clipped by the ScrollView. Bottom padding: safe-area-aware
                // via safeAreaPadding + fixed dock clearance.
                quickSwapFAB
                    .padding(.trailing, 20)
                    .padding(.bottom, 106) // dock (~90 pt) + 16 pt breathing room
            }
            .navigationTitle("Exchange")
            .navigationBarTitleDisplayMode(.large)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationDestination(for: Exchange.self) { exchange in
                if exchange.isQuickSwap {
                    QuickSwapDetailView(exchange: exchange, currentUserId: vm.currentSonexUserId ?? "")
                        .hidesDock()
                } else {
                    ActiveExchangeView(
                        exchange: exchange,
                        currentUserId: vm.currentSonexUserId ?? "",
                        counterparty: vm.counterpartyCache[exchange.id]
                    )
                    .hidesDock()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingMyCode = true } label: {
                        Label("My Code", systemImage: "qrcode")
                    }
                    .foregroundStyle(Color.sonexMilk)
                    .accessibilityLabel("Show my code")
                }
            }
            // ── Data load task ────────────────────────────────────────────────
            // Kept separate from the Realtime subscription so that a SwiftUI
            // re-render (caused by @Observable changes like isLoadingActive)
            // never cancels a half-completed fetch.  `id: "load"` means SwiftUI
            // only restarts this task when the identity string changes, not on
            // every body re-evaluation.
            .task(id: "load") {
                if vm.currentSonexUserId == nil {
                    vm.currentSonexUserId = try? await db.getCurrentSonexUserId()
                }
                await vm.loadActiveExchanges()
            }
            // Live updates (OPS-01): the shared user channel announces any
            // change to my exchanges or their messages; re-fetch the list.
            .onReceive(NotificationCenter.default.publisher(for: .liveUserChange)) { note in
                guard let change = note.object as? LiveChange, change.table != .friendships else { return }
                Task { await vm.loadActiveExchanges() }
            }
            .task(id: vm.activeExchanges.map(\.id)) { await unread.load() }
            .onChange(of: router.selectedTab) { _, tab in
                if tab == .exchange { Task { await vm.loadActiveExchanges() } }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && router.selectedTab == .exchange {
                    Task { await vm.loadActiveExchanges() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .pushNavigation)) { _ in
                Task { await vm.loadActiveExchanges() }
            }
            .sheet(isPresented: $showingQuickSwap, onDismiss: {
                linkedToken = nil
                Task { await vm.loadActiveExchanges() }
            }) {
                QuickSwapCartView(linkedToken: linkedToken)
            }
            .sheet(isPresented: $showingMyCode) { MyCodeView() }
            // A /u/<token> link opened Sonex: start a Quick Swap to that buyer.
            .task(id: quickSwapLinks.pendingToken) {
                guard let token = quickSwapLinks.pendingToken else { return }
                quickSwapLinks.pendingToken = nil
                linkedToken = token
                showingQuickSwap = true
            }
        }
    }

    // MARK: - Active Exchanges Section

    private var activeExchangesSection: some View {
        Section {
            if vm.isLoadingActive && vm.activeExchanges.isEmpty {
                loadingRow(label: "Loading exchanges…")
            } else if vm.activeExchanges.isEmpty && !vm.isLoadingActive {
                emptyRow(
                    icon: "arrow.left.arrow.right.circle",
                    text: "No active exchanges"
                )
            } else {
                ForEach(vm.activeExchanges) { exchange in
                    NavigationLink(value: exchange) {
                        ActiveExchangeRow(
                            exchange: exchange,
                            counterparty: vm.counterpartyCache[exchange.id],
                            currentUserId: vm.currentSonexUserId,
                            unread: unread.count(for: exchange.id)
                        )
                    }
                    .buttonStyle(.plain)

                    Divider()
                        .background(Color.sonexMilk.opacity(0.08))
                        .padding(.leading, 72)
                }
            }
        } header: {
            sectionHeader(
                title: "Active Exchanges",
                badge: vm.activeExchanges.isEmpty ? nil : vm.activeExchanges.count
            )
        }
    }

    // MARK: - Quick Swap FAB

    private var quickSwapFAB: some View {
        Button {
            showingQuickSwap = true
        } label: {
            ZStack {
                Circle()
                    .fill(Color.sonexAccent)
                    .frame(width: 56, height: 56)
                    .shadow(color: Color.sonexAccent.opacity(0.45), radius: 12, y: 4)
                Image(systemName: "arrow.triangle.swap")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.sonexEspresso)
            }
        }
        .accessibilityLabel("Quick Swap")
    }

    // MARK: - Shared sub-views

    private func sectionHeader(title: String, badge: Int?) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.sonexMilk.opacity(0.55))
                .textCase(.uppercase)
                .tracking(0.6)

            if let badge, badge > 0 {
                Text("\(badge)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.sonexEspresso)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.sonexAccent, in: Capsule())
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        // Pinned header: translucent so the backdrop glow shows through.
        .background(.ultraThinMaterial.opacity(0.6))
    }

    private func loadingRow(label: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(Color.sonexAccent)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.9))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
    }

    private func emptyRow(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.9))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 16)
    }


}

// MARK: - ActiveExchangeRow

private struct ActiveExchangeRow: View {
    let exchange: Exchange
    let counterparty: SonexUser?
    let currentUserId: String?
    /// Unread messages / offer updates (SNX-69).
    var unread: Int = 0

    var body: some View {
        HStack(spacing: 12) {
            // Avatar
            avatarView

            // Info
            VStack(alignment: .leading, spacing: 4) {
                Text(counterpartyName)
                    .font(.system(size: 15, weight: unread > 0 ? .bold : .semibold))
                    .foregroundStyle(Color.sonexMilk)

                Text(subtitleText)
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.5))
                    .lineLimit(1)
            }

            Spacer()

            // Status pill + chevron
            VStack(alignment: .trailing, spacing: 6) {
                ExchangeStatusPill(status: exchange.status)

                if isMyTurn {
                    Text("Your turn")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.sonexAccent)
                }
            }

            UnreadBadge(count: unread)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.sonexMilk.opacity(0.25))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var avatarView: some View {
        AvatarView(user: counterparty, size: 44)
    }

    private var counterpartyName: String {
        guard let cp = counterparty else { return "…" }
        return cp.displayName ?? cp.username
    }

    private var subtitleText: String {
        let handle = "@\(counterparty?.username ?? "…")"
        // SNX-99: the seller opened it, so it isn't "their offer" to you.
        if exchange.isOpenSellerOffer {
            return "\(handle) · \(exchange.sellerId == currentUserId ? "You offered to sell" : "Offer to sell")"
        }
        guard exchange.isQuickSwap else { return handle }
        let total = QuickSwapCart.format(cents: QuickSwapCart.cents(exchange.offerAmt ?? 0))
        return "\(handle) · Quick Swap · \(total)"
    }

    /// True when it is the current user's turn to act (i.e. the other party moved last).
    private var isMyTurn: Bool {
        guard let me = currentUserId,
              let lastActor = exchange.lastActorId else { return false }
        return exchange.status.isOpen && lastActor != me
    }

}

// MARK: - ExchangeStatusPill

struct ExchangeStatusPill: View {
    let status: ExchangeStatus

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(background, in: Capsule())
    }

    private var label: String { status.displayName }

    private var background: Color {
        switch status {
        // Retro status pills: Neon offer, mustard counter, Wine accepted,
        // Olive completed, Spicy declined.
        case .offer:     return Color.sonexAccent.opacity(0.18)
        case .counter:   return Color.sonexWarning.opacity(0.22)
        case .accepted:  return Color.sonexWine
        case .completed: return Color.sonexOlive
        case .rejected, .cancelled: return Color.sonexError.opacity(0.20)
        }
    }

    private var foreground: Color {
        switch status {
        case .offer:     return Color.sonexAccent
        case .counter:   return Color.sonexWarning
        case .accepted:  return Color.sonexAccent
        case .completed: return Color.sonexMilk
        case .rejected, .cancelled: return Color.sonexError
        default:         return Color.sonexMilk.opacity(0.7)
        }
    }
}
