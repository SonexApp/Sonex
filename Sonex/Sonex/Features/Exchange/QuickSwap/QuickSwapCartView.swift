//
//  QuickSwapCartView.swift
//  Sonex
//
//  SNX-83e: the seller's side of a Quick Swap. Pick listed records (each at
//  its listed price, editable for this sale only), check the total, scan the
//  buyer's code, confirm who it's going to, send. Then wait for the buyer,
//  with Cancel until they confirm. Cash only in v1 (Q-56).
//

import SwiftUI
import SonexShared

@MainActor
@Observable
final class QuickSwapCartModel {
    enum Phase: Equatable {
        case cart
        case scanning
        case confirmBuyer(token: String)
        case sending
        case sent
    }

    var records: [VinylEntry] = []
    var search = ""
    var cart = QuickSwapCart()
    var phase: Phase = .cart
    var buyer: ReceiveCodeOwner?
    var exchange: Exchange?
    var isLoading = true
    var errorMessage: String?
    var scanError: String?

    private let db = SonexDBManager.shared

    var filtered: [VinylEntry] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return records }
        return records.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
    }

    func record(_ id: String) -> VinylEntry? { records.first { $0.id == id } }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            await db.sweepQuickSwaps()
            records = try await db.fetchMyListedRecords()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// A QR was read: make sure it's a Sonex code and see whose it is.
    func handleScanned(_ string: String) async {
        guard phase == .scanning else { return }
        guard let token = ReceiveCodeLink.token(from: string) else {
            scanError = "That isn't a Sonex code. Ask the buyer to open Profile → My Code."
            return
        }
        do {
            buyer = try await db.peekReceiveToken(token)
            scanError = nil
            phase = .confirmBuyer(token: token)
        } catch {
            scanError = error.localizedDescription
        }
    }

    /// A `/u/<token>` link opened from the Camera app.
    func useLinkedToken(_ token: String) async {
        phase = .scanning
        await handleScanned(ReceiveCodeLink.url(for: token))
        if phase == .scanning, let scanError { errorMessage = scanError; phase = .cart }
    }

    func send(token: String) async {
        phase = .sending
        do {
            exchange = try await db.createQuickSwap(receiveToken: token, cart: cart)
            phase = .sent
        } catch {
            errorMessage = error.localizedDescription
            phase = .cart
        }
    }

    func cancel() async {
        guard let exchange else { return }
        do {
            self.exchange = try await db.cancelQuickSwap(exchangeId: exchange.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshExchange() async {
        guard let id = exchange?.id, let fresh = try? await db.fetchExchange(id: id) else { return }
        exchange = fresh
    }
}

struct QuickSwapCartView: View {
    /// A code from a `/u/<token>` link, if the cart was opened by one.
    var linkedToken: String?

    @Environment(\.dismiss) private var dismiss
    @State private var model = QuickSwapCartModel()
    @State private var editingPriceFor: VinylEntry?
    @State private var priceText = ""

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                switch model.phase {
                case .cart, .confirmBuyer:
                    cartContent
                case .scanning:
                    scanner
                case .sending:
                    ProgressView("Sending…").tint(Color.sonexAccent).foregroundStyle(Color.sonexMilk)
                case .sent:
                    sentContent
                }
            }
            .navigationTitle("Quick Swap")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.phase == .sent ? "Done" : "Close") { dismiss() }
                        .foregroundStyle(Color.sonexMilk)
                }
            }
            .errorAlert($model.errorMessage)
            .alert("Price for this sale", isPresented: Binding(
                get: { editingPriceFor != nil }, set: { if !$0 { editingPriceFor = nil } })) {
                TextField("0.00", text: $priceText).keyboardType(.decimalPad)
                Button("Set") {
                    if let record = editingPriceFor, let cents = QuickSwapCart.parseCents(priceText) {
                        model.cart.setPrice(cents, for: record.id)
                    }
                    editingPriceFor = nil
                }
                Button("Cancel", role: .cancel) { editingPriceFor = nil }
            } message: {
                Text("Only this Quick Swap uses it; the listing keeps its price.")
            }
            .confirmationDialog(
                "Send to @\(model.buyer?.username ?? "")?",
                isPresented: Binding(
                    get: { if case .confirmBuyer = model.phase { return true } else { return false } },
                    set: { if !$0, case .confirmBuyer = model.phase { model.phase = .cart } }),
                titleVisibility: .visible
            ) {
                if case .confirmBuyer(let token) = model.phase {
                    Button("Send \(QuickSwapCart.format(cents: model.cart.totalCents))") {
                        Task { await model.send(token: token) }
                    }
                }
                Button("Cancel", role: .cancel) { model.phase = .cart }
            } message: {
                Text("\(model.cart.lines.count) record\(model.cart.lines.count == 1 ? "" : "s") to \(model.buyer?.name ?? "the buyer"). They'll confirm, pay you in person, then tap Complete.")
            }
        }
        .task {
            await model.load()
            if let linkedToken { await model.useLinkedToken(linkedToken) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .liveUserChange)) { note in
            guard let change = note.object as? LiveChange, change.exchangeId == model.exchange?.id else { return }
            Task { await model.refreshExchange() }
        }
        .interactiveDismissDisabled(model.phase == .sending)
    }

    // MARK: Cart

    private var cartContent: some View {
        VStack(spacing: 0) {
            if model.isLoading {
                Spacer(); ProgressView().tint(Color.sonexAccent); Spacer()
            } else if model.records.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "tag").font(.system(size: 32)).foregroundStyle(Color.sonexMilk.opacity(0.3))
                    Text("List a record for sale to use Quick Swap.")
                        .font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.6))
                        .multilineTextAlignment(.center)
                }
                .padding()
                Spacer()
            } else {
                List {
                    ForEach(model.filtered) { record in
                        recordRow(record)
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .searchable(text: $model.search, prompt: "Search your For Sale records")
            }
            checkoutBar
        }
    }

    private func recordRow(_ record: VinylEntry) -> some View {
        let inCart = model.cart.contains(record.id)
        let line = model.cart.lines.first { $0.vinylEntryId == record.id }
        return HStack(spacing: 12) {
            CachedAsyncImageView(url: record.coverArtUrl) {
                RoundedRectangle(cornerRadius: CoverStyle.cornerRadius).fill(Color.sonexSurfaceElevated)
            }
            .scaledToFill()
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))

            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.sonexMilk).lineLimit(1)
                Text(record.artist).font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6)).lineLimit(1)
            }
            Spacer()
            if let line {
                Button {
                    priceText = String(format: "%.2f", Double(line.priceCents) / 100)
                    editingPriceFor = record
                } label: {
                    Text(QuickSwapCart.format(cents: line.priceCents))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.sonexAccent)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.sonexAccent.opacity(0.15), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit price, \(QuickSwapCart.format(cents: line.priceCents))")
            } else if let price = record.askingPrice {
                Text(QuickSwapCart.format(cents: QuickSwapCart.cents(price)))
                    .font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.6))
            }
            Image(systemName: inCart ? "checkmark.circle.fill" : "plus.circle")
                .font(.title3)
                .foregroundStyle(inCart ? Color.sonexAccent : Color.sonexMilk.opacity(0.5))
        }
        .contentShape(Rectangle())
        .onTapGesture { model.cart.toggle(record.id, listedPrice: record.askingPrice) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(inCart ? .isSelected : [])
        .accessibilityHint(inCart ? "Removes it from the Quick Swap" : "Adds it to the Quick Swap")
    }

    private var checkoutBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text("\(model.cart.lines.count) record\(model.cart.lines.count == 1 ? "" : "s")")
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
                Spacer()
                Text(QuickSwapCart.format(cents: model.cart.totalCents))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Color.sonexMilk)
            }
            if let problem = model.cart.problem, !model.cart.isEmpty {
                Text(problem).font(.caption).foregroundStyle(Color.sonexWarning)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                model.scanError = nil
                model.phase = .scanning
            } label: {
                Label("Scan Buyer's Code", systemImage: "qrcode.viewfinder")
                    .font(.headline)
                    .foregroundStyle(Color.sonexEspresso)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.sonexAccent.opacity(model.cart.isValid ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(!model.cart.isValid)
        }
        .padding()
        .background(.ultraThinMaterial)
    }

    // MARK: Scanner

    private var scanner: some View {
        ZStack(alignment: .bottom) {
            CodeScannerView(onCode: { code in Task { await model.handleScanned(code) } },
                          onFailure: { message in model.errorMessage = message; model.phase = .cart })
                .ignoresSafeArea()
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color.sonexAccent, lineWidth: 3)
                .frame(width: 250, height: 250)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            VStack(spacing: 10) {
                Text(model.scanError ?? "Scan the code on the buyer's phone (Profile → My Code).")
                    .font(.subheadline)
                    .foregroundStyle(model.scanError == nil ? Color.sonexMilk : Color.sonexWarning)
                    .multilineTextAlignment(.center)
                Button("Back to Cart") { model.phase = .cart }
                    .foregroundStyle(Color.sonexAccent)
            }
            .padding()
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial)
        }
    }

    // MARK: Sent

    private var sentContent: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: statusIcon)
                .font(.system(size: 52))
                .foregroundStyle(Color.sonexAccent)
            Text(statusTitle)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.sonexMilk)
                .multilineTextAlignment(.center)
            Text(statusDetail)
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            if model.exchange?.status == .offer {
                ProgressView().tint(Color.sonexAccent)
                Button("Cancel Quick Swap", role: .destructive) { Task { await model.cancel() } }
                    .padding(.top, 8)
            }
            Spacer()
        }
        .padding()
    }

    private var buyerName: String { "@\(model.buyer?.username ?? "buyer")" }
    private var total: String { QuickSwapCart.format(cents: model.cart.totalCents) }

    private var statusIcon: String {
        switch model.exchange?.status {
        case .accepted: return "banknote"
        case .completed: return "checkmark.seal.fill"
        case .rejected, .cancelled: return "xmark.circle"
        default: return "hourglass"
        }
    }

    private var statusTitle: String {
        switch model.exchange?.status {
        case .accepted: return "\(buyerName) confirmed"
        case .completed: return "Sold!"
        case .rejected: return "\(buyerName) declined"
        case .cancelled: return "Quick Swap closed"
        default: return "Waiting for \(buyerName)…"
        }
    }

    private var statusDetail: String {
        switch model.exchange?.status {
        case .accepted: return "Collect \(total) in person. The records move to them when they tap Complete."
        case .completed: return "The records are in \(buyerName)'s collection."
        case .rejected, .cancelled: return "The records are available again."
        default: return "They'll see it in their Exchanges tab. It expires in 15 minutes if they don't confirm."
        }
    }
}
