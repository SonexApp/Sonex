//
//  CounterOfferSheet.swift
//  Sonex
//
//  SNX-10 / REQ-13 — counter an offer with new terms.
//
//  Each party can only change their own side:
//    Seller — swap which of their records is offered, set the cash amount,
//             or drop the buyer's trade record and ask for cash instead.
//    Buyer  — swap or remove their trade record, and set the cash amount.
//  The server re-validates ownership and turn order (submit_counter).
//

import SwiftUI
import SonexShared

@MainActor
@Observable
private final class CounterOfferViewModel {
    let exchange: Exchange
    let isSeller: Bool
    private let original: ExchangeTerms
    private let currentOwnRecord: VinylEntry?

    let recordPicker = OwnRecordPickerModel()
    var cashText: String
    /// Seller only: keep the buyer's trade record in the deal.
    var keepTheirRecord: Bool

    var isSubmitting = false
    var errorMessage: String?

    private let db = SonexDBManager.shared

    init(exchange: Exchange, isSeller: Bool, ownRecord: VinylEntry?) {
        self.exchange = exchange
        self.isSeller = isSeller
        self.original = ExchangeTerms(of: exchange)
        self.currentOwnRecord = ownRecord
        self.keepTheirRecord = exchange.buyingId != nil
        self.cashText = exchange.offerAmt.map { $0.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) } ?? ""
    }

    func load() async {
        await recordPicker.load(preselected: currentOwnRecord)
    }

    var hasTheirRecord: Bool { exchange.buyingId != nil }

    /// Cash: empty means none; anything else must parse.
    private var cash: Double?? {
        let trimmed = cashText.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .some(nil) }
        return ExchangeLimits.parseCash(trimmed).map { .some($0) }
    }

    var terms: ExchangeTerms? {
        guard let cash else { return nil }
        let selected = recordPicker.selectedRecord?.id
        if isSeller {
            guard let selected else { return nil }
            return ExchangeTerms(sellingId: selected,
                                 buyingId: keepTheirRecord ? exchange.buyingId : nil,
                                 offerAmt: cash)
        } else {
            return ExchangeTerms(sellingId: original.sellingId, buyingId: selected, offerAmt: cash)
        }
    }

    var validationHint: String? {
        guard let terms else {
            return isSeller && recordPicker.selectedRecord == nil
                ? "Choose the record you're offering."
                : "Enter a valid cash amount, or leave it empty."
        }
        if let cashHint = terms.cashHint { return cashHint }
        if !terms.isValid {
            return terms.buyingId == nil
                ? "A cash-only offer must be at least $\(Int(ExchangeLimits.minCashOnly))."
                : "The buyer needs to put up a record or some cash."
        }
        if terms == original { return "Change at least one term to counter." }
        return nil
    }

    var canSubmit: Bool { validationHint == nil && !isSubmitting }

    func submit() async -> Exchange? {
        guard canSubmit, let terms else { return nil }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            return try await db.submitCounter(exchangeId: exchange.id, terms: terms)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

struct CounterOfferSheet: View {
    let onSubmitted: (Exchange) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var vm: CounterOfferViewModel

    /// - Parameters:
    ///   - ownRecord: the current user's record currently in the deal, if any.
    init(exchange: Exchange, isSeller: Bool, ownRecord: VinylEntry?, onSubmitted: @escaping (Exchange) -> Void) {
        self.onSubmitted = onSubmitted
        _vm = State(initialValue: CounterOfferViewModel(exchange: exchange, isSeller: isSeller, ownRecord: ownRecord))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        // Cash first, then records (owner, Nov 20).
                        CashAmountField(
                            text: $vm.cashText,
                            label: vm.isSeller ? "Cash you're asking for (optional, minimum $2)" : "Cash you're adding (optional, minimum $2)",
                            minimum: ExchangeLimits.minCashOnly
                        )
                        recordSection
                        if vm.isSeller && vm.hasTheirRecord { theirRecordToggle }
                        footer
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Counter Offer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.sonexMilk)
                }
            }
            .alert("Couldn't send counter", isPresented: Binding(
                get: { vm.errorMessage != nil },
                set: { if !$0 { vm.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { vm.errorMessage = nil }
            } message: {
                Text(vm.errorMessage ?? "")
            }
        }
        .task { await vm.load() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var recordSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ExchangeZoneLabel(text: vm.isSeller ? "Your record" : "Your trade record (optional)")
            OwnRecordPicker(
                model: vm.recordPicker,
                prompt: vm.isSeller ? "Select the record you'll trade" : "Tap again to remove it",
                allowsDeselect: !vm.isSeller
            )
        }
    }

    private var theirRecordToggle: some View {
        Toggle(isOn: $vm.keepTheirRecord) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Include their trade record")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk)
                Text("Turn off to ask for cash only.")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.5))
            }
        }
        .tint(Color.sonexAccent)
        .padding(14)
        .background(Color.sonexMilk.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let hint = vm.validationHint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.5))
                    .frame(maxWidth: .infinity)
            }
            ExchangeSubmitButton(title: "Send Counter", busyTitle: "Sending…",
                                 isEnabled: vm.canSubmit, isBusy: vm.isSubmitting) {
                Task {
                    if let updated = await vm.submit() {
                        onSubmitted(updated)
                        dismiss()
                    }
                }
            }
        }
    }
}
