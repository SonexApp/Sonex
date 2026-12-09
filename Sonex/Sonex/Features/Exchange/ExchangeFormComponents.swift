//
//  ExchangeFormComponents.swift
//  Sonex
//
//  Building blocks shared by MakeOfferView and CounterOfferSheet:
//  picking one of your own records (crate menu + grid) and entering cash.
//

import SwiftUI
import SonexShared

// MARK: - Own-record picker model

/// Loads the current user's crates and the records in the selected crate,
/// and tracks which single record is selected.
@MainActor
@Observable
final class OwnRecordPickerModel {
    private(set) var crates: [CrateWithCount] = []
    private(set) var selectedCrate: CrateWithCount?
    private(set) var entries: [VinylEntry] = []
    var selectedRecord: VinylEntry?

    private(set) var isLoadingCrates = false
    private(set) var isLoadingEntries = false
    var errorMessage: String?

    private let db = SonexDBManager.shared

    /// - Parameter preselected: a record to start selected (e.g. the one
    ///   already in the exchange being countered).
    func load(preselected: VinylEntry? = nil) async {
        selectedRecord = preselected
        isLoadingCrates = true
        defer { isLoadingCrates = false }
        do {
            crates = try await db.fetchCratesWithCounts()
            if let crate = crates.first(where: { $0.name == "For Sale" }) ?? crates.first {
                await select(crate)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Shows a crate's records. The selection is kept across crates.
    func select(_ crate: CrateWithCount) async {
        selectedCrate = crate
        isLoadingEntries = true
        defer { isLoadingEntries = false }
        do {
            entries = try await db.fetchVinylEntries(inCrate: crate.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggle(_ entry: VinylEntry, allowsDeselect: Bool) {
        if selectedRecord?.id == entry.id {
            if allowsDeselect { selectedRecord = nil }
        } else {
            selectedRecord = entry
        }
    }
}

// MARK: - Own-record picker view

struct OwnRecordPicker: View {
    @Bindable var model: OwnRecordPickerModel
    var prompt = "Select one record to offer  (1-for-1)"
    /// When true, tapping the selected record clears it (record is optional).
    var allowsDeselect = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.errorMessage != nil {
                ExchangeFormNote(text: "Couldn't load your records. Check your connection and try again.")
            } else if model.isLoadingCrates {
                ExchangeFormProgress(label: "Loading your crates…")
            } else if model.crates.isEmpty {
                ExchangeFormNote(text: "You have no crates. Add records to your collection first.")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ExchangeFieldLabel(text: "Select crate")
                    Menu {
                        ForEach(model.crates, id: \.id) { crate in
                            Button(crate.name) { Task { await model.select(crate) } }
                        }
                    } label: {
                        HStack {
                            Text(model.selectedCrate?.name ?? "Choose a crate")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.sonexMilk)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption)
                                .foregroundStyle(Color.sonexMilk.opacity(0.5))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(Color.sonexMilk.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    ExchangeFieldLabel(text: prompt)
                    if model.isLoadingEntries {
                        ExchangeFormProgress(label: "Loading records…")
                    } else if model.entries.isEmpty {
                        ExchangeFormNote(text: "This crate has no records.")
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3),
                                  spacing: 12) {
                            ForEach(model.entries, id: \.id) { entry in
                                TradeRecordTile(vinyl: entry,
                                                isSelected: model.selectedRecord?.id == entry.id) {
                                    model.toggle(entry, allowsDeselect: allowsDeselect)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Cash field

struct CashAmountField: View {
    @Binding var text: String
    var label = "Offer amount"
    /// Optional asking price, used to show "% of asking".
    var askingPrice: Double?
    /// Smallest allowed amount (cash-only offers); 0 means any amount.
    var minimum: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExchangeFieldLabel(text: label)

            HStack(spacing: 6) {
                Text("$")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk)
                TextField("0", text: $text)
                    .keyboardType(.decimalPad)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk)
                    .tint(Color.sonexAccent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.sonexMilk.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            if !text.isEmpty, ExchangeLimits.parseCash(text) == nil {
                Text("Enter an amount up to $\(Int(ExchangeLimits.maxCash).formatted()).")
                    .font(.caption)
                    .foregroundStyle(Color.sonexError.opacity(0.8))
            } else if minimum > 0, let entered = ExchangeLimits.parseCash(text), entered < minimum {
                Text("Minimum $\(Int(minimum)).")
                    .font(.caption)
                    .foregroundStyle(Color.sonexError.opacity(0.8))
            } else if let listed = askingPrice, listed > 0, let entered = ExchangeLimits.parseCash(text) {
                let pct = Int((entered / listed) * 100)
                Text("\(pct)% of asking price")
                    .font(.caption)
                    .foregroundStyle(pct >= 100 ? Color.sonexSuccess : Color.sonexAccent)
            }
        }
    }
}

// MARK: - Small shared pieces

struct ExchangeFieldLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Color.sonexMilk.opacity(0.55))
            .textCase(.uppercase)
    }
}

struct ExchangeZoneLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption)
            .fontWeight(.semibold)
            .foregroundStyle(Color.sonexMilk.opacity(0.55))
            .textCase(.uppercase)
            .tracking(0.5)
    }
}

struct ExchangeFormProgress: View {
    let label: String
    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexMilk))
                .scaleEffect(0.8)
            Text(label)
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
}

struct ExchangeFormNote: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Color.sonexMilk.opacity(0.4))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
    }
}

/// Primary amber submit button used by the offer and counter forms.
struct ExchangeSubmitButton: View {
    let title: String
    let busyTitle: String
    let isEnabled: Bool
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if isBusy {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexBackground))
                        .scaleEffect(0.85)
                }
                Text(isBusy ? busyTitle : title)
                    .font(.body.weight(.semibold))
            }
            .foregroundStyle(Color.sonexBackground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(isEnabled && !isBusy ? Color.sonexAccent : Color.sonexMilk.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .disabled(!isEnabled || isBusy)
    }
}

// MARK: - TradeRecordTile

struct TradeRecordTile: View {
    let vinyl: VinylEntry
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    CoverImage(url: vinyl.coverArtUrl) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().aspectRatio(1, contentMode: .fill)
                        default:
                            Rectangle()
                                .fill(Color.sonexMilk.opacity(0.08))
                                .aspectRatio(1, contentMode: .fit)
                                .overlay(Image(systemName: "music.note").foregroundStyle(Color.sonexMilk.opacity(0.3)))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(Color.sonexAccent)
                            .background(Color.sonexBackground, in: Circle())
                            .padding(4)
                    }
                }

                Text(vinyl.title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.sonexMilk)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(vinyl.artist)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.sonexMilk.opacity(0.5))
                    .lineLimit(1)
            }
            .padding(8)
            .background(isSelected ? Color.sonexAccent.opacity(0.18) : Color.sonexMilk.opacity(0.06))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.sonexAccent : Color.clear, lineWidth: 1.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .animation(.easeInOut(duration: 0.15), value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(vinyl.title) by \(vinyl.artist)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
