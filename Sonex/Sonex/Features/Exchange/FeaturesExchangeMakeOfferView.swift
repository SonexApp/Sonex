//
//  MakeOfferView.swift
//  Sonex
//
//  Make an offer on a vinyl record listed in a public crate.
//  Reached from the "Make Offer" button in a public crate (PublicCrateView).
//
//  Zone 1 — Target record (prefilled, read-only)
//  Zone 2 — Offer type: Trade (1-for-1 from own crates) or Buy (cash amount)
//  Zone 3 — Opening message that starts the chat thread
//  Submit  — Disabled until valid; calls createExchange (opening message included)
//

import SwiftUI
import SonexShared

// MARK: - Offer Mode

private enum OfferMode: String, CaseIterable, Identifiable {
    case trade = "Trade"
    case buy   = "Buy"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .trade: return "arrow.triangle.swap"
        case .buy:   return "dollarsign.circle"
        }
    }
}

// MARK: - View Model

@MainActor
@Observable
private final class MakeOfferViewModel {
    // MARK: Input context
    let targetRecord: VinylEntry

    // MARK: State — Zone 2
    var offerMode: OfferMode = .trade

    // Trade path — shared picker
    let recordPicker = OwnRecordPickerModel()
    var selectedTradeRecord: VinylEntry? { recordPicker.selectedRecord }

    // Buy path
    var offerAmountText: String = ""

    // MARK: State — Zone 3
    var messageText: String = ""

    // MARK: Loading / error
    var isSubmitting = false
    var submissionError: String?
    var didSubmitSuccessfully = false

    private let db = SonexDBManager.shared

    init(targetRecord: VinylEntry) {
        self.targetRecord = targetRecord
    }

    // MARK: - Validation

    var isFormValid: Bool {
        let message = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, message.count <= ExchangeLimits.maxMessageLength else { return false }
        switch offerMode {
        case .trade: return selectedTradeRecord != nil && offerTerms.isValid
        case .buy:   return offerAmount != nil && offerTerms.isValid
        }
    }

    /// Cash amount — non-nil only in Buy mode with a valid positive number.
    var offerAmount: Double? {
        guard offerMode == .buy else { return nil }
        return ExchangeLimits.parseCash(offerAmountText)
    }

    var offerTerms: ExchangeTerms {
        ExchangeTerms(
            sellingId: targetRecord.id,
            buyingId: offerMode == .trade ? selectedTradeRecord?.id : nil,
            offerAmt: offerAmount
        )
    }

    // MARK: - Submission

    func submit() async {
        guard isFormValid else { return }
        isSubmitting = true
        submissionError = nil
        defer { isSubmitting = false }

        do {
            // seller = owner of the target record; buyer = the caller (resolved
            // server-side from the session, never sent from the client).
            _ = try await db.createExchange(
                sellerId: targetRecord.ownerId,
                terms: offerTerms,
                firstMessage: messageText.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            didSubmitSuccessfully = true
        } catch {
            submissionError = error.localizedDescription
        }
    }
}

// MARK: - MakeOfferView

struct MakeOfferView: View {
    let targetRecord: VinylEntry

    @Environment(\.dismiss) private var dismiss
    @State private var vm: MakeOfferViewModel

    init(targetRecord: VinylEntry) {
        self.targetRecord = targetRecord
        self._vm = State(initialValue: MakeOfferViewModel(targetRecord: targetRecord))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()

                ScrollView {
                    VStack(spacing: 24) {
                        zone1TargetRecord
                        zone2Offer
                        zone3Message
                        submitButton
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("Make an Offer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Color.sonexMilk)
                }
            }
            .alert("Submission Error", isPresented: Binding(
                get: { vm.submissionError != nil },
                set: { if !$0 { vm.submissionError = nil } }
            )) {
                Button("OK", role: .cancel) { vm.submissionError = nil }
            } message: {
                Text(vm.submissionError ?? "")
            }
            .onChange(of: vm.didSubmitSuccessfully) { _, success in
                if success { dismiss() }
            }
        }
        .task { await vm.recordPicker.load() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Zone 1: Target Record

    private var zone1TargetRecord: some View {
        VStack(alignment: .leading, spacing: 12) {
            zoneLabel("You're making an offer on")

            HStack(spacing: 14) {
                // Cover art
                CoverImage(url: targetRecord.coverArtUrl) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(1, contentMode: .fill)
                    default:
                        Rectangle()
                            .fill(Color.sonexMilk.opacity(0.08))
                            .overlay(
                                Image(systemName: "music.note")
                                    .foregroundStyle(Color.sonexMilk.opacity(0.4))
                            )
                    }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text(targetRecord.title)
                        .font(.headline)
                        .foregroundStyle(Color.sonexMilk)
                        .lineLimit(2)

                    Text(targetRecord.artist)
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexAccent)
                        .lineLimit(1)

                    if let price = targetRecord.askingPrice, price > 0 {
                        Text(String(format: "Listed at $%.0f", price))
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk.opacity(0.55))
                    }
                }

                Spacer()
            }
            .padding(14)
            .background(Color.sonexMilk.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Zone 2: Offer Type

    private var zone2Offer: some View {
        VStack(alignment: .leading, spacing: 16) {
            zoneLabel("Your Offer")

            // Mode picker
            HStack(spacing: 0) {
                ForEach(OfferMode.allCases) { mode in
                    offerModeTab(mode)
                }
            }
            .background(Color.sonexMilk.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))

            // Mode content
            switch vm.offerMode {
            case .trade:
                tradeContent
            case .buy:
                buyContent
            }
        }
    }

    private func offerModeTab(_ mode: OfferMode) -> some View {
        let isSelected = vm.offerMode == mode
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                vm.offerMode = mode
            }
        } label: {
            Label(mode.rawValue, systemImage: mode.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color.sonexBackground : Color.sonexMilk.opacity(0.55))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(isSelected ? Color.sonexAccent : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .padding(3)
    }

    // MARK: Trade / Buy content

    private var tradeContent: some View {
        OwnRecordPicker(model: vm.recordPicker)
    }

    private var buyContent: some View {
        CashAmountField(text: $vm.offerAmountText, askingPrice: targetRecord.askingPrice,
                        minimum: ExchangeLimits.minCashOnly)
    }

    // MARK: - Zone 3: Message

    private var zone3Message: some View {
        VStack(alignment: .leading, spacing: 8) {
            zoneLabel("Your Message")

            TextField(
                "Write a message to start the conversation…",
                text: $vm.messageText,
                axis: .vertical
            )
            .lineLimit(4...8)
            .foregroundStyle(Color.sonexMilk)
            .tint(Color.sonexAccent)
            .padding(14)
            .background(Color.sonexMilk.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(
                        vm.messageText.isEmpty ? Color.clear : Color.sonexAccent.opacity(0.5),
                        lineWidth: 1
                    )
            )

            Text("This message will open the exchange thread.")
                .font(.caption2)
                .foregroundStyle(Color.sonexMilk.opacity(0.4))
        }
    }

    // MARK: - Submit

    private var submitButton: some View {
        ExchangeSubmitButton(title: "Send Offer", busyTitle: "Sending Offer…",
                             isEnabled: vm.isFormValid, isBusy: vm.isSubmitting) {
            Task { await vm.submit() }
        }
    }

    private func zoneLabel(_ text: String) -> some View { ExchangeZoneLabel(text: text) }
}
