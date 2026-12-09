//
//  OfferToSellSheet.swift
//  Sonex
//
//  SNX-99: "Offer to sell". From someone's Wishlist crate, the viewer offers
//  one of their own copies of a record that person wants. It's a normal
//  exchange with the viewer as seller; the Wishlist owner (buyer) answers
//  with accept / counter / decline. The server (`create_seller_offer`)
//  checks ownership, the Wishlist match, blocks and the $2 minimum.
//

import SwiftUI
import SonexShared

struct OfferToSellSheet: View {
    /// The record on their Wishlist.
    let wanted: VinylEntry
    /// The Wishlist owner (`users.id`), who becomes the buyer.
    let buyerId: String
    /// The viewer's own copies that match (usually one).
    let myCopies: [VinylEntry]
    var onSent: (Exchange) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var selected: VinylEntry?
    @State private var priceText = ""
    @State private var message = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        wantedCard
                        copyPicker
                        CashAmountField(text: $priceText, label: "Your price (minimum $2)",
                                        minimum: ExchangeLimits.minCashOnly)
                        messageField
                        footer
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Offer to Sell")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.sonexMilk)
                }
            }
            .errorAlert($errorMessage, title: "Couldn't send offer")
        }
        .onAppear { if selected == nil, let first = myCopies.first { choose(first) } }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Sections

    private var wantedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ExchangeZoneLabel(text: "On their Wishlist")
            HStack(spacing: 14) {
                CoverImage(url: wanted.coverArtUrl) { phase in
                    if case .success(let image) = phase {
                        image.resizable().aspectRatio(1, contentMode: .fill)
                    } else {
                        Rectangle()
                            .fill(Color.sonexMilk.opacity(0.08))
                            .overlay(Image(systemName: "music.note").foregroundStyle(Color.sonexMilk.opacity(0.4)))
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(wanted.title)
                        .font(.headline)
                        .foregroundStyle(Color.sonexMilk)
                        .lineLimit(2)
                    Text(wanted.artist)
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexAccent)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Color.sonexMilk.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var copyPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            ExchangeZoneLabel(text: myCopies.count > 1 ? "Which copy you're selling" : "Your copy")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(myCopies, id: \.id) { copy in
                    TradeRecordTile(vinyl: copy, isSelected: selected?.id == copy.id) { choose(copy) }
                }
            }
        }
    }

    private var messageField: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExchangeZoneLabel(text: "Message (optional)")
            TextField("Say hi, mention the condition…", text: $message, axis: .vertical)
                .lineLimit(3...6)
                .foregroundStyle(Color.sonexMilk)
                .tint(Color.sonexAccent)
                .padding(14)
                .background(Color.sonexMilk.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .onChange(of: message) { _, new in
                    if new.count > ExchangeLimits.maxMessageLength {
                        message = String(new.prefix(ExchangeLimits.maxMessageLength))
                    }
                }
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let hint = validationHint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.75))
                    .frame(maxWidth: .infinity)
            }
            Text("They can accept, counter or decline. It shows up in Exchanges.")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.75))
                .frame(maxWidth: .infinity)
            ExchangeSubmitButton(title: "Send Offer", busyTitle: "Sending…",
                                 isEnabled: validationHint == nil && !isSubmitting, isBusy: isSubmitting) {
                Task { await submit() }
            }
        }
    }

    // MARK: - Logic

    /// Picking a copy fills in its asking price when it's listed.
    private func choose(_ copy: VinylEntry) {
        selected = copy
        if copy.forSale, let asking = copy.askingPrice, asking > 0 {
            priceText = asking.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
        }
    }

    private var price: Double? { ExchangeLimits.parseCash(priceText) }

    /// Inline hint like the counter sheet; nil when it can be sent.
    private var validationHint: String? {
        if selected == nil { return "Choose the copy you're selling." }
        guard let price else { return "Enter your price." }
        if price < ExchangeLimits.minCashOnly { return "The price must be at least $\(Int(ExchangeLimits.minCashOnly))." }
        return nil
    }

    private func submit() async {
        guard validationHint == nil, let selected, let price else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let exchange = try await SonexDBManager.shared.createSellerOffer(
                buyerId: buyerId, sellingId: selected.id, amount: price, message: message)
            onSent(exchange)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
