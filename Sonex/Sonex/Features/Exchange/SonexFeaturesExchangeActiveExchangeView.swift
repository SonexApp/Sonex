//
//  ActiveExchangeView.swift
//  Sonex
//
//  PRD §5.2 — Full active exchange detail screen.
//  Zones: A (parties + stat chips), B (vinyl panels + cash chip), C (message thread).
//  Action row driven entirely by status + lastActorId.
//  Realtime: messages INSERT + exchanges UPDATE, both unsubscribed on disappear.
//

import SwiftUI
import Supabase
import SonexShared

// MARK: - View Model

@MainActor
@Observable
private final class ActiveExchangeViewModel {
    private let db = SonexDBManager.shared

    // MARK: Exchange state (mutable — updated via realtime)
    var exchange: Exchange

    // MARK: Parties
    let currentUserId: String           // sonex user id (profiles.id)
    var currentUser: SonexUser?
    var counterparty: SonexUser?
    /// Message being reported from its context menu (SNX-29).
    var reportingMessage: SonexMessage?

    // MARK: Stats
    var currentUserStats: UserStats?
    var counterpartyStats: UserStats?
    var counterpartyListingCount: Int = 0   // vinyl_entries.for_sale == true

    // MARK: Vinyl
    var soldVinyl: VinylEntry?      // sellingId → seller's record
    var boughtVinyl: VinylEntry?    // buyingId  → buyer's record

    // MARK: Messages
    var messages: [SonexMessage] = []
    var messageBody: String = ""
    var isSendingMessage = false

    // MARK: Loading / error
    var isLoading = true
    var errorMessage: String?

    // MARK: Navigation
    var navigateToCompleted = false
    var showingCounterSheet = false
    var showingRejectConfirmation = false
    var showingCompleteConfirmation = false

    // MARK: Init

    init(exchange: Exchange, currentUserId: String) {
        self.exchange = exchange
        self.currentUserId = currentUserId
    }

    // MARK: Computed

    /// True when the current user is waiting for the counterparty to act.
    var isWaiting: Bool {
        exchange.lastActorId == currentUserId
    }

    /// Whether the current user initiated the exchange (is the buyer).
    var isBuyer: Bool { exchange.buyerId == currentUserId }

    /// Whether the current user owns the target record (is the seller).
    var isSeller: Bool { exchange.sellerId == currentUserId }

    /// Open exchanges always have both parties; only completed history can
    /// lose one to account deletion.
    var counterpartyId: String {
        (isSeller ? exchange.buyerId : exchange.sellerId) ?? ""
    }

    // MARK: Perspective-aware panel helpers
    //
    // Left  panel = always the current user's "side".
    // Right panel = always the counterparty's "side".
    //
    // Buyer  perspective: left = buyingId record or cash, right = sellingId record (target)
    // Seller perspective: left = sellingId record (their listing), right = buyingId record or cash

    /// The vinyl record the current user is putting forward, if any.
    var myVinyl: VinylEntry? {
        isBuyer ? boughtVinyl : soldVinyl
    }

    /// The vinyl record the counterparty is putting forward, if any.
    var theirVinyl: VinylEntry? {
        isBuyer ? soldVinyl : boughtVinyl
    }

    /// Cash is always the buyer's contribution. Show it on the left when the
    /// current user is the buyer, and on the right when they are the seller.
    var cashIsOnLeft: Bool { isBuyer }

    /// Placeholder text for the current user's left panel.
    var myPanelPlaceholder: String {
        isBuyer ? "Your trade record" : "Your listing"
    }

    /// Placeholder text for the counterparty's right panel.
    var theirPanelPlaceholder: String {
        isBuyer ? "Their listing" : "Their trade record"
    }

    // MARK: Load

    func loadAll() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let usersTask:   Void = loadUsers()
            async let vinylTask:   Void = loadVinyl()
            async let messagesTask: Void = loadMessages()
            _ = await (usersTask, vinylTask, messagesTask)
        }
    }

    private func loadUsers() async {
        do {
            async let meTask = db.fetchCurrentUser()
            async let cpTask = db.fetchUserById(counterpartyId)
            let (me, cp) = try await (meTask, cpTask)
            currentUser = me
            counterparty = cp

            // Stats — fire concurrently
            async let myStatsTask  = db.fetchUserStats(for: currentUserId)
            async let cpStatsTask  = db.fetchUserStats(for: counterpartyId)
            let (myStats, cpStats) = try await (myStatsTask, cpStatsTask)
            currentUserStats = myStats
            counterpartyStats = cpStats

            // Listing count for counterparty — fetch their for_sale entries
            let cpListings: [VinylEntry] = try await SonexDBManager.shared.supabase
                .from("vinyl_entries")
                .select("id")
                .eq("owner_id", value: counterpartyId)
                .eq("for_sale", value: true)
                .execute()
                .value
            counterpartyListingCount = cpListings.count
        } catch {
            print("⚠️ [ActiveExchangeVM] loadUsers: \(error)")
        }
    }

    private func loadVinyl() async {
        do {
            let pair = try await db.hydratedRecords(for: exchange)
            soldVinyl  = pair.sold
            boughtVinyl = pair.bought
        } catch {
            print("⚠️ [ActiveExchangeVM] loadVinyl: \(error)")
        }
    }

    func loadMessages() async {
        do {
            messages = try await db.fetchMessages(exchangeId: exchange.id)
        } catch {
            print("⚠️ [ActiveExchangeVM] loadMessages: \(error)")
        }
    }

    // MARK: Actions

    func sendMessage() async {
        let body = messageBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        isSendingMessage = true
        defer { isSendingMessage = false }
        do {
            #if DEBUG
            print("""
            📨 [sendMessage] ─────────────────────────────────
              Exchange : \(exchange.id)
              Sender   : \(currentUserId) (\(currentUser?.username ?? "me"))
              Receiver : \(counterpartyId) (\(counterparty?.username ?? "counterparty"))
              Body     : \(body)
            ───────────────────────────────────────────────────
            """)
            #endif

            try await db.sendMessage(
                exchangeId: exchange.id,
                recieverId: counterpartyId,
                body: body
            )
            messageBody = ""
            // Optimistic append — realtime will also fire but de-dup by id is safe
            // since loadMessages fetches the full list on realtime insert anyway.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func respond(action: ExchangeAction) async {
        do {
            let updated = try await db.respondToExchange(
                exchangeId: exchange.id,
                action: action
            )
            exchange = updated
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Applies an exchange returned by an RPC (e.g. after a counter).
    func apply(_ updated: Exchange) {
        let recordsChanged = updated.sellingId != exchange.sellingId || updated.buyingId != exchange.buyingId
        let justCompleted = updated.status == .completed && exchange.status != .completed
        exchange = updated
        if recordsChanged { Task { await loadVinyl() } }
        if justCompleted {
            // The other party completed it — this device's collection is stale.
            Task {
                await db.clearAllVinylEntriesCache()
                await db.clearCratesCache()
            }
        }
    }

    func completeSwap() async {
        do {
            let updated = try await db.completeSwap(exchangeId: exchange.id)
            exchange = updated
            navigateToCompleted = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Realtime decode helpers

    func applyMessageInsert(_ action: InsertAction) {
        let decoder = JSONDecoder()
        if let msg = try? action.decodeRecord(as: SonexMessage.self, decoder: decoder) {
            // Avoid duplicates (optimistic or double-fire)
            if !messages.contains(where: { $0.id == msg.id }) {
                messages.append(msg)
            }
        }
    }

    func applyExchangeUpdate(_ action: UpdateAction) {
        let decoder = JSONDecoder()
        if let updated = try? action.decodeRecord(as: Exchange.self, decoder: decoder) {
            apply(updated)
        }
    }
}

// MARK: - Root View

struct ActiveExchangeView: View {
    let exchange: Exchange
    let currentUserId: String

    @State private var vm: ActiveExchangeViewModel
    @State private var scrollProxy: ScrollViewProxy?
    @Environment(\.dismiss) private var dismiss

    private let db = SonexDBManager.shared

    init(exchange: Exchange, currentUserId: String) {
        self.exchange = exchange
        self.currentUserId = currentUserId
        _vm = State(initialValue: ActiveExchangeViewModel(
            exchange: exchange,
            currentUserId: currentUserId
        ))
    }

    var body: some View {
        ZStack {
            Color.sonexCharcoal.ignoresSafeArea()

            if vm.isLoading {
                ProgressView()
                    .tint(Color.sonexAmber)
            } else {
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 20) {
                                zoneA
                                    .padding(.horizontal, 16)
                                zoneB
                                    .padding(.horizontal, 16)
                                actionRow
                                    .padding(.horizontal, 16)
                                zoneC
                                    .padding(.horizontal, 16)
                                    .padding(.bottom, 8)
                            }
                            .padding(.top, 16)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .onAppear { scrollProxy = proxy }
                        .onChange(of: vm.messages.count) {
                            if let last = vm.messages.last {
                                withAnimation {
                                    proxy.scrollTo(last.id, anchor: .bottom)
                                }
                            }
                        }
                    }

                    // Sticky reply bar (messaging closes once an exchange is declined or closed)
                    if vm.exchange.status != .rejected && vm.exchange.status != .cancelled {
                        replyBar
                    }
                }
            }
        }
        .navigationTitle("Exchange")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let counterparty = vm.counterparty {
                ToolbarItem(placement: .topBarTrailing) {
                    // Blocking closes this exchange server-side.
                    UserSafetyMenu(user: counterparty) { dismiss() }
                }
            }
        }
        .sheet(item: $vm.reportingMessage) { message in
            ReportSheet(target: .message, targetId: message.id,
                        subject: "message from @\(vm.counterparty?.username ?? "user")")
        }
        .onAppear { PushNotifications.shared.visibleExchangeId = vm.exchange.id }
        .onDisappear {
            if PushNotifications.shared.visibleExchangeId == vm.exchange.id {
                PushNotifications.shared.visibleExchangeId = nil
            }
        }
        .toolbarColorScheme(.dark, for: .navigationBar)
        .alert("Error", isPresented: Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )) {
            Button("OK") { vm.errorMessage = nil }
        } message: {
            Text(vm.errorMessage ?? "")
        }
        .confirmationDialog(
            "Decline this exchange?",
            isPresented: $vm.showingRejectConfirmation,
            titleVisibility: .visible
        ) {
            Button("Decline", role: .destructive) {
                Task { await vm.respond(action: .reject) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
        .confirmationDialog(
            "Complete this exchange?",
            isPresented: $vm.showingCompleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Complete Exchange") {
                Task { await vm.completeSwap() }
            }
            Button("Not Yet", role: .cancel) {}
        } message: {
            Text("Only do this once you've met up and both records have changed hands. Ownership transfers and can't be undone.")
        }
        .sheet(isPresented: $vm.showingCounterSheet) {
            CounterOfferSheet(
                exchange: vm.exchange,
                isSeller: vm.isSeller,
                ownRecord: vm.myVinyl
            ) { updated in
                vm.apply(updated)
            }
        }
        .navigationDestination(isPresented: $vm.navigateToCompleted) {
            CompletedExchangeView(exchange: vm.exchange)
        }
        .task(id: "load") {
            await vm.loadAll()
        }
        .task(id: "realtime") {
            await subscribeRealtime()
        }
        .onDisappear {
            Task {
                await db.messagesChannel(for: exchange.id).unsubscribe()
                await db.exchangeStatusChannel(for: exchange.id).unsubscribe()
            }
        }
    }

    // MARK: - Zone A: Parties + Stat Chips

    private var zoneA: some View {
        VStack(spacing: 16) {
            HStack(spacing: 0) {
                // Counterparty (always on the left)
                partyCard(
                    user: vm.counterparty,
                    stats: vm.counterpartyStats,
                    listingCount: vm.counterpartyListingCount,
                    label: "Counterparty",
                    role: vm.isBuyer ? "Seller" : "Buyer"
                )

                // Swap icon bridge
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(width: 36)

                // Current user (always on the right)
                partyCard(
                    user: vm.currentUser,
                    stats: vm.currentUserStats,
                    listingCount: nil,      // listing count shown for counterparty only per spec
                    label: "You",
                    role: vm.isBuyer ? "Buyer" : "Seller"
                )
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func partyCard(
        user: SonexUser?,
        stats: UserStats?,
        listingCount: Int?,
        label: String,
        role: String
    ) -> some View {
        VStack(spacing: 10) {
            // Avatar
            Circle()
                .fill(avatarColor(for: user))
                .frame(width: 52, height: 52)
                .overlay {
                    Text(avatarInitials(for: user))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.black)
                }

            // Name + role badge
            VStack(spacing: 4) {
                Text(user.map { $0.displayName ?? $0.username } ?? "…")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("@\(user?.username ?? "…")")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                // Role pill
                Text(role)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(role == "Buyer" ? Color.sonexAmber : .white.opacity(0.7))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        role == "Buyer"
                            ? Color.sonexAmber.opacity(0.18)
                            : Color.white.opacity(0.10),
                        in: Capsule()
                    )
            }

            // Stat chips
            if let stats {
                HStack(spacing: 6) {
                    statChip(value: stats.exchangesCount, icon: "arrow.left.arrow.right", label: "swaps")
                    if let listingCount {
                        statChip(value: listingCount, icon: "tag.fill", label: "listings")
                    }
                }
            } else {
                ProgressView()
                    .scaleEffect(0.6)
                    .tint(Color.sonexAmber)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func statChip(value: Int, icon: String, label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .medium))
            Text("\(value)")
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.10), in: Capsule())
        .accessibilityLabel("\(value) \(label)")
    }

    // MARK: - Zone B: Vinyl Panels + Cash Chip
    //
    // Layout rule: left panel = counterparty's side, right panel = current user's side.
    //
    // Buyer  view: left = sellingId record (their listing), right = buyingId record (or cash chip)
    // Seller view: left = buyingId record (their trade), right = sellingId record (our listing)
    //
    // The cash chip belongs on whichever side the buyer occupies.
    // cashIsOnLeft = true when the buyer is the current user, but since the current
    // user is now on the RIGHT, cash goes right when cashIsOnLeft is true.

    private var zoneB: some View {
        HStack(alignment: .top, spacing: 12) {
            // ── Left panel (counterparty's side) ──────────────────────────
            VStack(spacing: 6) {
                vinylPanel(
                    entry: vm.theirVinyl,
                    placeholder: vm.theirPanelPlaceholder
                )
                // Cash belongs to the buyer. Show it under the left panel
                // only when the current user IS the seller (buyer is on the left).
                if !vm.cashIsOnLeft, let amt = vm.exchange.offerAmt, amt > 0 {
                    cashChip(amount: amt, isSupplement: vm.exchange.buyingId != nil)
                }
            }

            Image(systemName: "arrow.triangle.swap")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.top, 28)

            // ── Right panel (current user's side) ─────────────────────────
            VStack(spacing: 6) {
                vinylPanel(
                    entry: vm.myVinyl,
                    placeholder: vm.myPanelPlaceholder
                )
                // Cash belongs to the buyer. Show it under the right panel
                // only when the current user IS the buyer.
                if vm.cashIsOnLeft, let amt = vm.exchange.offerAmt, amt > 0 {
                    cashChip(amount: amt, isSupplement: vm.exchange.buyingId != nil)
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func vinylPanel(entry: VinylEntry?, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Cover art area
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let entry, let urlString = entry.coverArtUrl, let url = URL(string: urlString) {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let img):
                                img.resizable().scaledToFill()
                            default:
                                vinylPlaceholderIcon
                            }
                        }
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        vinylPlaceholderIcon
                    }
                }

            if let entry {
                Text(entry.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(entry.artist)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            } else {
                Text(placeholder)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.3))
                    .italic()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var vinylPlaceholderIcon: some View {
        Image(systemName: "opticaldisc")
            .font(.system(size: 28))
            .foregroundStyle(.white.opacity(0.15))
    }

    private func cashChip(amount: Double, isSupplement: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "plus")
                .font(.system(size: 9, weight: .bold))
            Text(isSupplement
                 ? "$\(Int(amount)) sweetener"   // buyer is adding cash on top of a trade record
                 : "$\(Int(amount)) cash offer")  // buyer has no trade record — cash-only
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(Color.sonexAmber)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.sonexAmber.opacity(0.15), in: Capsule())
    }

    // MARK: - Action Row

    @ViewBuilder
    private var actionRow: some View {
        switch vm.exchange.status {
        case .offer, .counter:
            if vm.isWaiting {
                WaitingLabel()
            } else {
                HStack(spacing: 10) {
                    CounterButton { vm.showingCounterSheet = true }
                    AcceptButton  { Task { await vm.respond(action: .accept) } }
                    RejectButton  { vm.showingRejectConfirmation = true }
                }
            }

        case .accepted:
            // The buyer completes it at the meetup once they have the record
            // (D-24: no confirm step; owner, Nov 19: buyer only, so a seller
            // can't mark a sale done without handing it over).
            HStack(spacing: 10) {
                if vm.isBuyer {
                    CompleteButton { vm.showingCompleteConfirmation = true }
                } else {
                    Text("At the meetup, the buyer marks this complete once they have the record.")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                RejectButton { vm.showingRejectConfirmation = true }
            }

        case .completed, .rejected, .cancelled:
            EmptyView()
        }
    }

    // MARK: - Zone C: Message Thread

    private var zoneC: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Thread")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
                .textCase(.uppercase)
                .tracking(0.5)

            if vm.messages.isEmpty {
                Text("No messages yet.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.3))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else {
                ForEach(vm.messages) { message in
                    MessageBubble(
                        message: message,
                        currentUserId: currentUserId,
                        onReport: { vm.reportingMessage = message }
                    )
                    .id(message.id)
                }
            }
        }
    }

    // MARK: - Reply Bar

    private var replyBar: some View {
        HStack(spacing: 10) {
            TextField("Message…", text: $vm.messageBody, axis: .vertical)
                .lineLimit(1...4)
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .tint(Color.sonexAmber)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
                Task { await vm.sendMessage() }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(
                        vm.messageBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? Color.white.opacity(0.2)
                            : Color.sonexAmber
                    )
            }
            .disabled(
                vm.messageBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || vm.isSendingMessage
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            Color.sonexCharcoal
                .shadow(.drop(color: .black.opacity(0.3), radius: 8, y: -2))
        )
    }

    // MARK: - Realtime

    private func subscribeRealtime() async {
        let msgChannel    = db.messagesChannel(for: exchange.id)
        let statusChannel = db.exchangeStatusChannel(for: exchange.id)

        let inserts = await msgChannel.postgresChange(
            InsertAction.self,
            schema: "public",
            table: "messages",
            filter: .eq("exchange_id", value: exchange.id)
        )
        let updates = await statusChannel.postgresChange(
            UpdateAction.self,
            schema: "public",
            table: "exchanges",
            filter: .eq("id", value: exchange.id)
        )

        do {
            try await msgChannel.subscribeWithError()
            try await statusChannel.subscribeWithError()
        } catch {
            vm.errorMessage = "Live updates aren't connecting. New messages will show when you reopen this exchange."
            return
        }

        async let messageLoop: Void = {
            for await change in inserts {
                await vm.applyMessageInsert(change)
            }
        }()
        async let statusLoop: Void = {
            for await change in updates {
                await vm.applyExchangeUpdate(change)
            }
        }()

        _ = await (messageLoop, statusLoop)
    }

    // MARK: - Avatar helpers

    private func avatarInitials(for user: SonexUser?) -> String {
        guard let user else { return "?" }
        let name = user.displayName ?? user.username
        return String(name.prefix(2).uppercased())
    }

    private func avatarColor(for user: SonexUser?) -> Color {
        Color.avatar(for: user?.id ?? "")
    }
}

// MARK: - Message Bubble

private struct MessageBubble: View {
    let message: SonexMessage
    let currentUserId: String
    /// Long-press → Report, on the other person's messages.
    var onReport: () -> Void = {}

    private var isSystem: Bool { message.isSystem }
    private var isMe: Bool    { message.senderId == currentUserId }

    var body: some View {
        if isSystem {
            systemPill
        } else {
            chatBubble
        }
    }

    private var systemPill: some View {
        Text(message.body ?? "")
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.5))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.08), in: Capsule())
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var chatBubble: some View {
        HStack {
            // Current user: right-aligned (amber). Counterparty: left-aligned (surface).
            if isMe { Spacer(minLength: 48) }

            Text(message.body ?? "")
                .font(.system(size: 14))
                .foregroundStyle(isMe ? Color.sonexTextOnAmber : Color.sonexTextPrimary)
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(
                    isMe ? Color.sonexAmber : Color.sonexSurfaceElevated,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )

            if !isMe { Spacer(minLength: 48) }
        }
        .contextMenu {
            if !isMe {
                Button { onReport() } label: {
                    Label("Report Message", systemImage: "exclamationmark.bubble")
                }
            }
        }
    }
}

// MARK: - Action Button Components

private struct WaitingLabel: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .tint(Color.white.opacity(0.5))
                .scaleEffect(0.8)
            Text("Waiting for counterparty…")
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 12)
    }
}

private struct CounterButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("Counter", systemImage: "arrow.2.squarepath")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct AcceptButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("Accept", systemImage: "checkmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.green, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }
}

private struct RejectButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("Decline", systemImage: "xmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.red.opacity(0.25), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct CompleteButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("Complete Exchange", systemImage: "arrow.triangle.swap")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color.sonexAmber, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Completed

struct CompletedExchangeView: View {
    let exchange: Exchange
    var body: some View {
        ZStack {
            Color.sonexCharcoal.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Color.green)
                Text("Swap Complete!")
                    .font(.title2.bold()).foregroundStyle(.white)
                Text("Your new record is in your Unsorted crate.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.6))
            }
        }
        .navigationTitle("Completed")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}
