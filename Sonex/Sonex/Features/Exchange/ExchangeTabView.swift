// ExchangeTabView.swift
// Sonex
//
// PRD §5.1 — Exchange tab: Active Exchanges list + Friends' Recent Swaps feed.
// Realtime: subscribes two myExchangesChannel channels (seller_id + buyer_id) on .task,
//           AND a messages channel so new chat messages also trigger a refresh.
// Unsubscribes on .onDisappear. Quick Swap FAB in the bottom-right corner.
// Local notifications: fires a UNUserNotificationCenter alert when a new exchange
// or message arrives while the app is in the background.

import SwiftUI
import Supabase
import SonexShared
import UserNotifications

// MARK: - View Model

@MainActor
@Observable
final class ExchangeTabViewModel {
    private let db = SonexDBManager.shared

    // MARK: State
    var activeExchanges: [Exchange] = []
    var recentSwaps: [Exchange] = []

    // Counterparty user cache: exchange.id → SonexUser
    var counterpartyCache: [String: SonexUser] = [:]

    // Hydrated vinyl cache: exchange.id → (sold, bought)
    var vinylCache: [String: (sold: VinylEntry?, bought: VinylEntry?)] = [:]

    var isLoadingActive = false
    var isLoadingSwaps  = false
    var errorMessage: String?

    var currentSonexUserId: String?

    // MARK: Load

    func loadAll() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadActiveExchanges() }
            group.addTask { await self.loadRecentSwaps() }
        }
    }

    func loadActiveExchanges() async {
        isLoadingActive = true
        defer { isLoadingActive = false }
        do {
            if currentSonexUserId == nil {
                currentSonexUserId = try await db.getCurrentSonexUserId()
            }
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

    func loadRecentSwaps() async {
        isLoadingSwaps = true
        defer { isLoadingSwaps = false }
        do {
            let exchanges = try await db.fetchFriendsRecentSwaps()
            recentSwaps = exchanges
            // Batch hydrate vinyl for the swaps feed in one pass
            await hydrateVinylBatch(for: exchanges)
            await hydrateCounterparties(for: exchanges)
        } catch is CancellationError {
            print("⚠️ [ExchangeTabViewModel] fetchFriendsRecentSwaps cancelled")
        } catch {
            print("❌ [ExchangeTabViewModel] fetchFriendsRecentSwaps: \(error)")
            // Non-fatal — friends feed silently fails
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
                let otherId = exchange.sellerId == me ? exchange.buyerId : exchange.sellerId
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

    /// One-shot batch vinyl hydration for a page of swaps — collects all IDs, one `.in()` call.
    private func hydrateVinylBatch(for exchanges: [Exchange]) async {
        let uncached = exchanges.filter { vinylCache[$0.id] == nil }
        guard !uncached.isEmpty else { return }
        do {
            let pairs = try await db.hydratedRecordsBatch(for: uncached)
            for (exchangeId, pair) in pairs {
                vinylCache[exchangeId] = pair
            }
        } catch {
            print("⚠️ [ExchangeTabViewModel] vinyl batch hydration: \(error)")
        }
    }
}

// MARK: - SonexDBManager batch helper (extension scoped to this file)
//
// Collects all sellingId/buyingId across a page of exchanges into one `.in()` query
// rather than N individual `hydratedRecords(for:)` calls.

private extension SonexDBManager {
    func hydratedRecordsBatch(
        for exchanges: [Exchange]
    ) async throws -> [String: (sold: VinylEntry?, bought: VinylEntry?)] {
        let allIds = Set(exchanges.flatMap { [$0.sellingId, $0.buyingId].compactMap { $0 } })
        guard !allIds.isEmpty else { return [:] }
        let rows: [VinylEntry] = try await supabase
            .from("vinyl_entries")
            .select()
            .in("id", value: Array(allIds))
            .execute()
            .value
        let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        return Dictionary(
            uniqueKeysWithValues: exchanges.map { ex in
                (ex.id, (sold: ex.sellingId.flatMap { byId[$0] }, bought: ex.buyingId.flatMap { byId[$0] }))
            }
        )
    }
}

// MARK: - Root View

struct ExchangeTabView: View {
    @State private var vm = ExchangeTabViewModel()
    @State private var showingQuickSwap = false
    @State private var navigationPath = NavigationPath()

    @Environment(TabRouter.self) private var router
    private let db = SonexDBManager.shared

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack {
                Color.sonexCharcoal.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        activeExchangesSection
                        friendsSwapsSection
                    }
                    .padding(.bottom, 16)
                }
                .refreshable {
                    await vm.loadAll()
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
                ActiveExchangeView(
                    exchange: exchange,
                    currentUserId: vm.currentSonexUserId ?? ""
                )
                .onAppear  { router.hideDock() }
                .onDisappear { router.showDock() }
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
                await vm.loadAll()
            }
            // ── Realtime subscription task ────────────────────────────────────
            // Runs indefinitely (async for-await). Separate from the load task
            // so neither blocks nor cancels the other.
            .task(id: "realtime") {
                // Wait until we have a user ID before subscribing.
                // If loadAll() hasn't resolved it yet we try once ourselves.
                if vm.currentSonexUserId == nil {
                    vm.currentSonexUserId = try? await db.getCurrentSonexUserId()
                }
                await subscribeRealtime()
            }
            .onDisappear {
                Task {
                    await db.myExchangesChannel(role: "seller_id").unsubscribe()
                    await db.myExchangesChannel(role: "buyer_id").unsubscribe()
                    await db.myMessagesChannel().unsubscribe()
                }
            }
            .sheet(isPresented: $showingQuickSwap) {
                // §5.6 — placeholder until QuickSwapSheet is built
                QuickSwapPlaceholderSheet()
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
                            currentUserId: vm.currentSonexUserId
                        )
                    }
                    .buttonStyle(.plain)

                    Divider()
                        .background(Color.white.opacity(0.08))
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

    // MARK: - Friends' Recent Swaps Section

    private var friendsSwapsSection: some View {
        Section {
            if vm.isLoadingSwaps && vm.recentSwaps.isEmpty {
                loadingRow(label: "Loading swaps…")
            } else if vm.recentSwaps.isEmpty && !vm.isLoadingSwaps {
                emptyRow(
                    icon: "person.2.circle",
                    text: "No recent swaps from people you follow"
                )
            } else {
                ForEach(vm.recentSwaps) { exchange in
                    FriendSwapRow(
                        exchange: exchange,
                        sellerUser: vm.counterpartyCache[exchange.id],
                        vinyl: vm.vinylCache[exchange.id]
                    )

                    Divider()
                        .background(Color.white.opacity(0.08))
                        .padding(.leading, 16)
                }
            }
        } header: {
            sectionHeader(title: "Friends' Recent Swaps", badge: nil)
        }
    }

    // MARK: - Quick Swap FAB

    private var quickSwapFAB: some View {
        Button {
            showingQuickSwap = true
        } label: {
            ZStack {
                Circle()
                    .fill(Color.sonexAmber)
                    .frame(width: 56, height: 56)
                    .shadow(color: Color.sonexAmber.opacity(0.45), radius: 12, y: 4)
                Image(systemName: "arrow.triangle.swap")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.black)
            }
        }
        .accessibilityLabel("Quick Swap")
    }

    // MARK: - Shared sub-views

    private func sectionHeader(title: String, badge: Int?) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .textCase(.uppercase)
                .tracking(0.6)

            if let badge, badge > 0 {
                Text("\(badge)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.sonexAmber, in: Capsule())
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.sonexCharcoal)
    }

    private func loadingRow(label: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(Color.sonexAmber)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
    }

    private func emptyRow(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundStyle(.white.opacity(0.2))
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.35))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 16)
    }

    // MARK: - Realtime

    private func subscribeRealtime() async {
        guard let me = vm.currentSonexUserId else { return }

        // Each call produces a fresh channel name so re-subscriptions after
        // .onDisappear always get a clean channel rather than a stale cached one.
        let sellerChannel  = db.myExchangesChannel(role: "seller_id")
        let buyerChannel   = db.myExchangesChannel(role: "buyer_id")
        // Watch the messages table so a new chat message also refreshes the tab.
        let messagesChannel = db.myMessagesChannel()

        let sellerChanges = await sellerChannel.postgresChange(
            AnyAction.self,
            schema: "public",
            table: "exchanges",
            filter: .eq("seller_id", value: me)
        )
        let buyerChanges = await buyerChannel.postgresChange(
            AnyAction.self,
            schema: "public",
            table: "exchanges",
            filter: .eq("buyer_id", value: me)
        )
        // Listen for INSERT on messages where the current user is the receiver.
        let messageChanges = await messagesChannel.postgresChange(
            AnyAction.self,
            schema: "public",
            table: "messages",
            filter: .eq("reciever_id", value: me)
        )

        await sellerChannel.subscribe()
        await buyerChannel.subscribe()
        await messagesChannel.subscribe()

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await change in sellerChanges {
                    await self.handleExchangeChange(change)
                }
            }
            group.addTask {
                for await change in buyerChanges {
                    await self.handleExchangeChange(change)
                }
            }
            group.addTask {
                for await change in messageChanges {
                    await self.handleMessageChange(change)
                }
            }
        }
    }

    // MARK: Exchange change handler

    @MainActor
    private func handleExchangeChange(_ change: AnyAction) async {
        // Exchange has explicit CodingKeys with snake_case raw values.
        // Do NOT add convertFromSnakeCase — that causes double-conversion
        // and every key becomes "not found".
        let decoder = JSONDecoder()
        switch change {
        case .insert(let action):
            if let record = try? action.decodeRecord(as: Exchange.self, decoder: decoder) {
                let isTerminal = record.status == .swapped || record.status == .rejected
                if !isTerminal {
                    await vm.upsertActive(record)
                    await scheduleLocalNotification(
                        title: "New Exchange",
                        body: "You have a new exchange offer.",
                        identifier: "exchange-insert-\(record.id)"
                    )
                }
            }
        case .update(let action):
            if let record = try? action.decodeRecord(as: Exchange.self, decoder: decoder) {
                let isTerminal = record.status == .swapped || record.status == .rejected
                if isTerminal {
                    vm.activeExchanges.removeAll { $0.id == record.id }
                } else {
                    await vm.upsertActive(record)
                    // Only notify when it's the current user's turn to act.
                    if let lastActor = record.lastActorId,
                       let me = vm.currentSonexUserId,
                       lastActor != me {
                        await scheduleLocalNotification(
                            title: "Exchange Updated",
                            body: "Your exchange has been updated — it's your turn.",
                            identifier: "exchange-update-\(record.id)-\(record.updatedAt ?? UUID().uuidString)"
                        )
                    }
                }
            }
        default:
            break
        }
    }

    // MARK: Message change handler

    @MainActor
    private func handleMessageChange(_ change: AnyAction) async {
        switch change {
        case .insert(let action):
            // SonexMessage has explicit CodingKeys — do NOT use convertFromSnakeCase.
            let decoder = JSONDecoder()
            if let message = try? action.decodeRecord(as: SonexMessage.self, decoder: decoder) {
                // Refresh the active exchanges list so updated-at ordering stays correct.
                await vm.loadActiveExchanges()
                // Fire a local notification for the new message.
                let body = message.body ?? "New message received."
                await scheduleLocalNotification(
                    title: "New Message",
                    body: body,
                    identifier: "message-\(message.id)"
                )
            }
        default:
            break
        }
    }

    // MARK: Local notifications

    /// Requests authorisation on first call, then schedules a one-shot
    /// local notification. No-ops if the app is in the foreground and the
    /// system would suppress it anyway.
    private func scheduleLocalNotification(
        title: String,
        body: String,
        identifier: String
    ) async {
        let center = UNUserNotificationCenter.current()

        // Request permission the first time (subsequent calls are no-ops).
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])

        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized ||
              settings.authorizationStatus == .provisional else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body  = body
        content.sound = .default

        // Trigger immediately (nil trigger = deliver right away).
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}

// MARK: - ActiveExchangeRow

private struct ActiveExchangeRow: View {
    let exchange: Exchange
    let counterparty: SonexUser?
    let currentUserId: String?

    var body: some View {
        HStack(spacing: 12) {
            // Avatar
            avatarView

            // Info
            VStack(alignment: .leading, spacing: 4) {
                Text(counterpartyName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)

                Text(subtitleText)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }

            Spacer()

            // Status pill + chevron
            VStack(alignment: .trailing, spacing: 6) {
                ExchangeStatusPill(status: exchange.status)

                if isMyTurn {
                    Text("Your turn")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.sonexAmber)
                }
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.25))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var avatarView: some View {
        Circle()
            .fill(avatarColor)
            .frame(width: 44, height: 44)
            .overlay {
                Text(initials)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.black)
            }
    }

    private var counterpartyName: String {
        guard let cp = counterparty else { return "…" }
        return cp.displayName ?? cp.username
    }

    private var subtitleText: String {
        "@\(counterparty?.username ?? "…")"
    }

    /// True when it is the current user's turn to act (i.e. the other party moved last).
    private var isMyTurn: Bool {
        guard let me = currentUserId,
              let lastActor = exchange.lastActorId else { return false }
        let isActive = exchange.status == .offer
            || exchange.status == .counter
            || exchange.status == .accepted
            || exchange.status == .confirmed
        return isActive && lastActor != me
    }

    private var initials: String {
        guard let cp = counterparty else { return "?" }
        let name = cp.displayName ?? cp.username
        return String(name.prefix(2).uppercased())
    }

    private var avatarColor: Color {
        let colors: [Color] = [
            .orange, .green, .blue, .purple, .pink, .cyan, .mint, .indigo, .sonexAmber
        ]
        let hash = abs((counterparty?.id ?? "").hashValue)
        return colors[hash % colors.count]
    }
}

// MARK: - FriendSwapRow

private struct FriendSwapRow: View {
    let exchange: Exchange
    let sellerUser: SonexUser?
    let vinyl: (sold: VinylEntry?, bought: VinylEntry?)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Parties line
            HStack(spacing: 4) {
                partyInitialBadge(sellerUser)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
                counterBadge
                Spacer()
                if let completedAt = exchange.completedAt {
                    Text(relativeDate(completedAt))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }

            // Vinyl titles
            HStack(spacing: 8) {
                vinylTile(vinyl?.sold)
                Image(systemName: "arrow.triangle.swap")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.35))
                vinylTile(vinyl?.bought)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func partyInitialBadge(_ user: SonexUser?) -> some View {
        Circle()
            .fill(Color.white.opacity(0.12))
            .frame(width: 24, height: 24)
            .overlay {
                Text(user.map { String(($0.displayName ?? $0.username).prefix(2).uppercased()) } ?? "?")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }

    // The buyer side doesn't have a cached user in the swap feed — show their initial
    // from the exchange data if available.
    private var counterBadge: some View {
        Circle()
            .fill(Color.white.opacity(0.12))
            .frame(width: 24, height: 24)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6))
            }
    }

    private func vinylTile(_ entry: VinylEntry?) -> some View {
        Group {
            if let entry {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(entry.artist)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            } else {
                Text("—")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.25))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func relativeDate(_ iso: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = formatter.date(from: iso) else { return "" }
        let rel = RelativeDateTimeFormatter()
        rel.unitsStyle = .abbreviated
        return rel.localizedString(for: date, relativeTo: .now)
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

    private var label: String {
        switch status {
        case .pending:   return "Pending"
        case .offer:     return "Offer"
        case .counter:   return "Counter"
        case .accepted:  return "Accepted"
        case .confirmed: return "Confirmed"
        case .swapped:   return "Swapped"
        case .rejected:  return "Rejected"
        }
    }

    private var background: Color {
        switch status {
        case .pending:   return Color.white.opacity(0.12)
        case .offer:     return Color.sonexAmber.opacity(0.20)
        case .counter:   return Color.blue.opacity(0.25)
        case .accepted:  return Color.green.opacity(0.25)
        case .confirmed: return Color.green.opacity(0.40)
        case .swapped:   return Color.green.opacity(0.55)
        case .rejected:  return Color.red.opacity(0.20)
        }
    }

    private var foreground: Color {
        switch status {
        case .offer:     return Color.sonexAmber
        case .accepted, .confirmed, .swapped: return Color.green
        case .rejected:  return Color.red.opacity(0.8)
        default:         return Color.white.opacity(0.7)
        }
    }
}

// MARK: - QuickSwap placeholder
// §5.6 will replace this.

private struct QuickSwapPlaceholderSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.sonexCharcoal.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "arrow.triangle.swap")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.sonexAmber)
                Text("Quick Swap")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                Text("§5.6 — coming next")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.4))
                Button("Dismiss") { dismiss() }
                    .foregroundStyle(Color.sonexAmber)
                    .padding(.top, 8)
            }
        }
    }
}
