//
//  QuickSwapDetailView.swift
//  Sonex
//
//  SNX-83f: a Quick Swap opened from the Exchanges tab. Both sides see the
//  records (cover, grades, price) and the total. The buyer confirms or
//  declines, pays in person, then taps Complete; the seller can cancel until
//  the buyer confirms. Updates live (OPS-01).
//

import SwiftUI
import SonexShared

struct QuickSwapDetailView: View {
    @State var exchange: Exchange
    let currentUserId: String

    @State private var items: [(item: QuickSwapItem, record: VinylEntry?)] = []
    @State private var counterparty: SonexUser?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var confirmingComplete = false
    private let db = SonexDBManager.shared

    private var isBuyer: Bool { exchange.buyerId == currentUserId }
    private var totalCents: Int { QuickSwapCart.cents(exchange.offerAmt ?? 0) }
    private var total: String { QuickSwapCart.format(cents: totalCents) }
    private var otherName: String { "@\(counterparty?.username ?? "…")" }

    var body: some View {
        ZStack {
            SonexBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    ForEach(items, id: \.item.id) { entry in
                        itemRow(entry.item, entry.record)
                    }
                    HStack {
                        Text("Total").font(.headline).foregroundStyle(Color.sonexMilk.opacity(0.7))
                        Spacer()
                        Text(total).font(.title2.weight(.bold)).foregroundStyle(Color.sonexMilk)
                    }
                    .padding(.top, 4)
                    actions
                }
                .padding()
            }
        }
        .navigationTitle("Quick Swap")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .errorAlert($errorMessage)
        .confirmationDialog("Did you pay \(total) to \(otherName)?", isPresented: $confirmingComplete, titleVisibility: .visible) {
            Button("Yes, Complete") { Task { await run { try await db.completeQuickSwap(exchangeId: exchange.id) } } }
            Button("Not Yet", role: .cancel) {}
        } message: {
            Text("The records move to your Unsorted crate. This can't be undone in the app.")
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .liveUserChange)) { note in
            guard let change = note.object as? LiveChange, change.exchangeId == exchange.id else { return }
            Task { if let fresh = try? await db.fetchExchange(id: exchange.id) { exchange = fresh } }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            AvatarView(user: counterparty, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(isBuyer ? "From \(otherName)" : "To \(otherName)")
                    .font(.headline).foregroundStyle(Color.sonexMilk)
                Text(statusLine).font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.7))
            }
            Spacer()
            ExchangeStatusPill(status: exchange.status)
        }
    }

    private var statusLine: String {
        switch exchange.status {
        case .offer:
            return isBuyer ? "Check the records, then confirm." : "Waiting for them to confirm."
        case .accepted:
            return isBuyer ? "Pay \(otherName) \(total) in person, then tap Complete."
                           : "They confirmed. Collect \(total) in person."
        case .completed: return isBuyer ? "The records are in your Unsorted crate." : "Sold."
        case .rejected: return "Declined."
        case .cancelled: return "Closed. The records are available again."
        case .counter: return ""
        }
    }

    private func itemRow(_ item: QuickSwapItem, _ record: VinylEntry?) -> some View {
        HStack(spacing: 12) {
            CachedAsyncImageView(url: record?.coverArtUrl) {
                RoundedRectangle(cornerRadius: CoverStyle.cornerRadius).fill(Color.sonexSurfaceElevated)
            }
            .scaledToFill()
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
            VStack(alignment: .leading, spacing: 3) {
                Text(record?.title ?? "Record removed").font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk).lineLimit(1)
                Text(record?.artist ?? "").font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6)).lineLimit(1)
                Text(grades(record)).font(.caption2).foregroundStyle(Color.sonexMilk.opacity(0.5))
            }
            Spacer()
            Text(QuickSwapCart.format(cents: item.priceCents))
                .font(.subheadline.weight(.bold)).foregroundStyle(Color.sonexAccent)
        }
        .padding(10)
        .background(Color.sonexMilk.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func grades(_ record: VinylEntry?) -> String {
        guard let record else { return "" }
        let media = record.mediaGrade.map { "Media \($0.rawValue)" }
        let sleeve = record.sleeveGrade.map { "Sleeve \($0.rawValue)" }
        return [media, sleeve].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 10) {
            if isBuyer && exchange.status == .offer {
                primaryButton("Confirm", icon: "checkmark") {
                    await run { try await db.respondQuickSwap(exchangeId: exchange.id, action: .confirm) }
                }
                Button("Decline", role: .destructive) {
                    Task { await run { try await db.respondQuickSwap(exchangeId: exchange.id, action: .decline) } }
                }
            } else if isBuyer && exchange.status == .accepted {
                primaryButton("Complete (I paid \(total))", icon: "checkmark.seal") { confirmingComplete = true }
                Button("Decline", role: .destructive) {
                    Task { await run { try await db.respondQuickSwap(exchangeId: exchange.id, action: .decline) } }
                }
            } else if !isBuyer && exchange.status == .offer {
                Button("Cancel Quick Swap", role: .destructive) {
                    Task { await run { try await db.cancelQuickSwap(exchangeId: exchange.id) } }
                }
            }
        }
        .disabled(isWorking)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    private func primaryButton(_ title: String, icon: String, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(Color.sonexEspresso)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func run(_ call: () async throws -> Exchange) async {
        isWorking = true
        defer { isWorking = false }
        do { exchange = try await call() } catch { errorMessage = error.localizedDescription }
    }

    private func load() async {
        await UnreadExchanges.shared.markRead(exchange.id)
        if let otherId = isBuyer ? exchange.sellerId : exchange.buyerId {
            counterparty = try? await db.fetchUserById(otherId)
        }
        do { items = try await db.fetchQuickSwapItems(exchangeId: exchange.id) }
        catch { errorMessage = error.localizedDescription }
    }
}
