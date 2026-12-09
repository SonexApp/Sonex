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

    /// Whether the current user is the buyer. Usually the buyer opened the
    /// exchange, but a seller can open one with "Offer to sell" (SNX-99);
    /// turns always follow `lastActorId`, never who opened it.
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

    /// BUG-35: the screen shows as soon as the records and messages are in
    /// (the header comes from the list row); profiles and stats fill in after.
    func loadAll() async {
        isLoading = soldVinyl == nil && messages.isEmpty
        async let usersTask: Void = loadUsers()
        async let vinylTask: Void = loadVinyl()
        async let messagesTask: Void = loadMessages()
        _ = await (vinylTask, messagesTask)
        isLoading = false
        await usersTask
    }

    private func loadUsers() async {
        do {
            async let meTask = db.fetchCurrentUser()
            async let cpTask = db.fetchUserById(counterpartyId)
            let (me, cp) = try await (meTask, cpTask)
            currentUser = me
            counterparty = cp

            // Stats and the listing count, all at once.
            nonisolated struct IdRow: Decodable, Sendable { let id: String }
            async let myStatsTask  = db.fetchUserStats(for: currentUserId)
            async let cpStatsTask  = db.fetchUserStats(for: counterpartyId)
            async let listingsTask: [IdRow] = SonexDBManager.shared.supabase
                .from("vinyl_entries")
                .select("id")
                .eq("owner_id", value: counterpartyId)
                .eq("for_sale", value: true)
                .execute()
                .value
            let (myStats, cpStats, cpListings) = try await (myStatsTask, cpStatsTask, listingsTask)
            currentUserStats = myStats
            counterpartyStats = cpStats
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

    /// A live event for this exchange (OPS-01): reload the thread, or re-read
    /// the exchange row for a status / terms change.
    func applyLiveChange(_ change: LiveChange) async {
        switch change.table {
        case .messages:
            await loadMessages()
        case .exchanges:
            if let updated = try? await db.fetchExchange(id: exchange.id) { apply(updated) }
        case .friendships:
            break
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

    /// - counterparty: already loaded by the list row (BUG-35), so the header shows at once.
    init(exchange: Exchange, currentUserId: String, counterparty: SonexUser? = nil) {
        self.exchange = exchange
        self.currentUserId = currentUserId
        let model = ActiveExchangeViewModel(exchange: exchange, currentUserId: currentUserId)
        model.counterparty = counterparty
        _vm = State(initialValue: model)
    }

    var body: some View {
        ZStack {
            SonexBackdrop()

            if vm.isLoading {
                ProgressView()
                    .tint(Color.sonexAccent)
            } else {
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 20) {
                                zoneA
                                    .padding(.horizontal, 16)
                                zoneB
                                    .padding(.horizontal, 16)
                                if vm.exchange.isOpenSellerOffer {
                                    sellerOfferNote
                                        .padding(.horizontal, 16)
                                }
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
        .onAppear {
            PushNotifications.shared.visibleExchangeId = vm.exchange.id
            // SNX-69: viewing the exchange reads it.
            UnreadExchanges.shared.openExchangeId = vm.exchange.id
            Task { await UnreadExchanges.shared.markRead(vm.exchange.id) }
        }
        .onDisappear {
            if PushNotifications.shared.visibleExchangeId == vm.exchange.id {
                PushNotifications.shared.visibleExchangeId = nil
            }
            if UnreadExchanges.shared.openExchangeId == vm.exchange.id {
                UnreadExchanges.shared.openExchangeId = nil
            }
            // Messages that arrived while it was open are read too.
            Task { await UnreadExchanges.shared.markRead(vm.exchange.id) }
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
        // Live updates (OPS-01): the shared user channel says this exchange or
        // its thread changed; re-read just that part.
        .onReceive(NotificationCenter.default.publisher(for: .liveUserChange)) { note in
            guard let change = note.object as? LiveChange, change.exchangeId == exchange.id else { return }
            Task {
                await vm.applyLiveChange(change)
                if change.table == .messages { await UnreadExchanges.shared.markRead(exchange.id) }
            }
        }
    }

    // MARK: - Zone A: Parties + Stat Chips

    private var zoneA: some View {
        VStack(spacing: 16) {
            HStack(spacing: 0) {
                // Counterparty (always on the left); tapping opens their profile.
                NavigationLink {
                    UserDetailsView(userId: vm.counterparty?.id ?? "")
                        .hidesDock()
                } label: {
                    partyCard(
                        user: vm.counterparty,
                        stats: vm.counterpartyStats,
                        listingCount: vm.counterpartyListingCount,
                        label: "Counterparty",
                        role: vm.isBuyer ? "Seller" : "Buyer"
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(vm.counterparty == nil)
                .accessibilityHint("Opens their profile")

                // Swap icon bridge
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.sonexMilk.opacity(0.4))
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
        .background(Color.sonexMilk.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func partyCard(
        user: SonexUser?,
        stats: UserStats?,
        listingCount: Int?,
        label: String,
        role: String
    ) -> some View {
        VStack(spacing: 10) {
            AvatarView(user: user, size: 52)

            // Name + role badge
            VStack(spacing: 4) {
                Text(user.map { $0.displayName ?? $0.username } ?? "…")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.sonexMilk)
                    .lineLimit(1)
                Text("@\(user?.username ?? "…")")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.sonexMilk.opacity(0.5))
                    .lineLimit(1)
                // Role pill
                Text(role)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(role == "Buyer" ? Color.sonexAccent : Color.sonexMilk.opacity(0.7))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        role == "Buyer"
                            ? Color.sonexAccent.opacity(0.18)
                            : Color.sonexMilk.opacity(0.10),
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
                    .tint(Color.sonexAccent)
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
        .foregroundStyle(Color.sonexMilk.opacity(0.75))
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.sonexMilk.opacity(0.10), in: Capsule())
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
                .foregroundStyle(Color.sonexMilk.opacity(0.4))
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
        .background(Color.sonexMilk.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func vinylPanel(entry: VinylEntry?, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Cover art area
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.sonexMilk.opacity(0.08))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let entry, let urlString = entry.coverArtUrl, !urlString.isEmpty {
                        CoverImage(url: urlString) { phase in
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
                    .foregroundStyle(Color.sonexMilk)
                    .lineLimit(2)
                Text(entry.artist)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.sonexMilk.opacity(0.55))
                    .lineLimit(1)
            } else {
                Text(placeholder)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.sonexMilk.opacity(0.3))
                    .italic()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var vinylPlaceholderIcon: some View {
        Image(systemName: "opticaldisc")
            .font(.system(size: 28))
            .foregroundStyle(Color.sonexMilk.opacity(0.15))
    }

    private func cashChip(amount: Double, isSupplement: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "plus")
                .font(.system(size: 9, weight: .bold))
            Text(isSupplement
                 ? "$\(Int(amount)) sweetener"   // buyer is adding cash on top of a trade record
                 : vm.exchange.isOpenSellerOffer
                    ? "$\(Int(amount)) price"     // SNX-99: the seller's asking price
                    : "$\(Int(amount)) cash offer")  // buyer has no trade record — cash-only
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(Color.sonexAccent)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.sonexAccent.opacity(0.15), in: Capsule())
    }

    // MARK: - Seller offer note (SNX-99)

    /// Says who made an "Offer to sell", so it doesn't read as the buyer's offer.
    private var sellerOfferNote: some View {
        let seller = "@\(vm.counterparty?.username ?? "the seller")"
        return Label(vm.isBuyer
                     ? "\(seller) offered to sell you this record from your Wishlist. Accept, counter or decline."
                     : "You offered to sell them this record from their Wishlist.",
                     systemImage: "tag.fill")
            .font(.subheadline)
            .foregroundStyle(Color.sonexMilk.opacity(0.85))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.sonexAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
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
                .foregroundStyle(Color.sonexMilk.opacity(0.4))
                .textCase(.uppercase)
                .tracking(0.5)

            if vm.messages.isEmpty {
                Text("No messages yet.")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.3))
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
                .foregroundStyle(Color.sonexMilk)
                .tint(Color.sonexAccent)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.sonexMilk.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
                Task { await vm.sendMessage() }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(
                        vm.messageBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? Color.sonexMilk.opacity(0.2)
                            : Color.sonexAccent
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
            Color.sonexBackground
                .shadow(.drop(color: .black.opacity(0.3), radius: 8, y: -2))
        )
    }

    // MARK: - Avatar helpers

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
            .foregroundStyle(Color.sonexMilk.opacity(0.5))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.sonexMilk.opacity(0.08), in: Capsule())
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var chatBubble: some View {
        HStack {
            // Current user: right-aligned (amber). Counterparty: left-aligned (surface).
            if isMe { Spacer(minLength: 48) }

            Text(message.body ?? "")
                .font(.system(size: 14))
                .foregroundStyle(isMe ? Color.sonexTextOnAccent : Color.sonexTextPrimary)
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(
                    isMe ? Color.sonexAccent : Color.sonexSurfaceElevated,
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
                .tint(Color.sonexMilk.opacity(0.5))
                .scaleEffect(0.8)
            Text("Waiting for counterparty…")
                .font(.system(size: 14))
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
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
                .foregroundStyle(Color.sonexMilk)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.sonexMilk.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct AcceptButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("Accept", systemImage: "checkmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.sonexEspresso)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.sonexSuccess, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                .foregroundStyle(Color.sonexMilk.opacity(0.8))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.sonexError.opacity(0.25), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct CompleteButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("Complete Exchange", systemImage: "arrow.triangle.swap")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.sonexEspresso)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Completed

struct CompletedExchangeView: View {
    let exchange: Exchange
    var body: some View {
        ZStack {
            SonexBackdrop()
            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Color.sonexSuccess)
                Text("Swap Complete!")
                    .font(.title2.bold()).foregroundStyle(Color.sonexMilk)
                Text("Your new record is in your Unsorted crate.")
                    .font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.6))
            }
        }
        .navigationTitle("Completed")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}
