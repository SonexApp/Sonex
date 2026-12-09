//
//  ConfirmationView.swift
//  Sonex
//
//  Created by Assistant on 4/14/26.
//
//  VIS-31: one summary card after a record is added (collection or Wishlist),
//  then Done / Add another record / View in Crates.
//

import SwiftUI
import SonexShared

struct ConfirmationView: View {
    @Bindable var registrationData: VinylRegistrationData
    private let dbManager = SonexDBManager.shared
    @State private var nfcManager = NFCManager()
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var isWritingTag = false
    @State private var tagWritten = false
    @Environment(\.dismiss) private var dismiss
    @Environment(TabRouter.self) private var router: TabRouter?

    let onComplete: (VinylEntry) -> Void

    var body: some View {
        ZStack {
            SonexBackdrop()

            if isLoading {
                ProgressView("Fetching your record…")
                    .tint(.sonexAccent)
                    .foregroundStyle(Color.sonexMilk.opacity(0.8))
            } else if let vinyl = registrationData.registeredVinyl {
                content(for: vinyl)
            } else {
                noAlbumView
            }
        }
        .task { await loadRegisteredVinyl() }
    }

    // MARK: State

    /// Wishlist adds never carry a tag (BUG-48).
    private var hasTag: Bool {
        !registrationData.isWishlist && registrationData.registeredVinyl?.nfcTagHash != nil
    }

    /// The tag still needs the record's link written to it.
    private var needsTagWrite: Bool {
        hasTag && !registrationData.tagAlreadyEncoded && !tagWritten
    }

    private var destination: String {
        // BUG-48: the destination is known from the flow, never assumed.
        registrationData.isWishlist ? "Wishlist" : "Unsorted"
    }

    // MARK: Layout

    private func content(for vinyl: VinylEntry) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                Label(registrationData.isWishlist ? "Added to your Wishlist" : "Added to your collection",
                      systemImage: registrationData.isWishlist ? "heart.fill" : "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.sonexAccent)
                    .accessibilityAddTraits(.isHeader)

                summaryCard(for: vinyl)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(Color.sonexError)
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) { actions(for: vinyl) }
    }

    private func summaryCard(for vinyl: VinylEntry) -> some View {
        VStack(spacing: 16) {
            cover(for: vinyl)
                .frame(maxWidth: 220)

            VStack(spacing: 4) {
                Text(vinyl.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Color.sonexMilk)
                Text(vinyl.artist)
                    .font(.headline)
                    .foregroundStyle(Color.sonexAccent)
                if let releaseLine = releaseLine(for: vinyl) {
                    Text(releaseLine)
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexMilk.opacity(0.75))
                }
            }
            .multilineTextAlignment(.center)

            Divider().overlay(Color.sonexMilk.opacity(0.15))

            VStack(spacing: 10) {
                factRow("Crate", value: destination, icon: registrationData.isWishlist ? "heart" : "square.stack.3d.up")
                if !registrationData.isWishlist {
                    if let grades = gradeLine(for: vinyl) {
                        factRow("Grade", value: grades, icon: "star")
                    }
                    if vinyl.forSale, let price = vinyl.askingPrice {
                        factRow("Listed at", value: price.formatted(.currency(code: "USD")), icon: "tag")
                    }
                }
                if let tagState {
                    factRow("Spin Tag", value: tagState, icon: "wave.3.right")
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color.sonexSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.sonexMilk.opacity(0.08)))
    }

    /// The saved cover, or (SNX-100) the record's generated sleeve when it
    /// couldn't be uploaded yet: the same art it will get once online.
    @ViewBuilder
    private func cover(for vinyl: VinylEntry) -> some View {
        let generated = GeneratedSleeveArt(title: vinyl.title, artist: vinyl.artist, recordId: vinyl.id)
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let url = vinyl.coverArtUrl, !url.isEmpty {
                    CachedAsyncImageView(url: url) { generated }
                        .scaledToFill()
                } else {
                    generated
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
            .shadow(color: .black.opacity(0.45), radius: 8, y: 4)
            .accessibilityHidden(true) // title and artist are read just below
    }

    private func factRow(_ title: String, value: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(Color.sonexAccent)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(Color.sonexMilk.opacity(0.75))
            Spacer(minLength: 8)
            Text(value)
                .fontWeight(.semibold)
                .foregroundStyle(Color.sonexMilk)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    private func actions(for vinyl: VinylEntry) -> some View {
        VStack(spacing: 10) {
            Button {
                if needsTagWrite { writeTag(for: vinyl) } else { onComplete(vinyl) }
            } label: {
                Group {
                    if isWritingTag {
                        ProgressView().tint(Color.sonexEspresso)
                    } else {
                        Text(needsTagWrite ? "Write Spin Tag" : "Done").fontWeight(.semibold)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(Color.sonexEspresso)
                .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isWritingTag)

            // A tag waiting for its link is written (or the flow cancelled) first.
            if !needsTagWrite {
                // In the wishlist → collection move (SNX-64), the caller needs
                // this record to finish the move, so the flow isn't restarted.
                if !registrationData.isWishlistMove {
                    Button("Add another record") { registrationData.reset() }
                        .buttonStyle(SecondaryActionStyle())
                }
                if !registrationData.isWishlist, !registrationData.isWishlistMove, let router {
                    Button("View in Crates") {
                        router.navigate(to: .collection)
                        onComplete(vinyl)
                    }
                    .buttonStyle(SecondaryActionStyle())
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(Color.sonexBackground.opacity(0.9))
    }

    private struct SecondaryActionStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.sonexMilk)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.black.opacity(configuration.isPressed ? 0.6 : 0.4), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.sonexMilk.opacity(0.6), lineWidth: 1))
        }
    }

    // MARK: Text

    /// "1991 · Wild Bunch", whichever parts are known.
    private func releaseLine(for vinyl: VinylEntry) -> String? {
        let parts = [vinyl.year.map { String($0) }, vinyl.label] // not "1,991" (BUG-37)
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func gradeLine(for vinyl: VinylEntry) -> String? {
        let parts = [vinyl.mediaGrade.map { "Media \($0.rawValue)" },
                     vinyl.sleeveGrade.map { "Sleeve \($0.rawValue)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var tagState: String? {
        guard hasTag else { return nil }
        if tagWritten { return "Written" }
        return registrationData.tagAlreadyEncoded ? "Linked" : "Ready to write"
    }

    // MARK: No record

    private var noAlbumView: some View {
        VStack(spacing: 16) {
            Image(systemName: "vinyl.circle")
                .font(.largeTitle)
                .foregroundStyle(Color.sonexAccent)
                .accessibilityHidden(true)
            Text("No Album Found")
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)
            Text(errorMessage ?? "This NFC tag is not associated with any album in your collection.")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.75))
                .multilineTextAlignment(.center)
            Button("Close") { dismiss() }
                .buttonStyle(SecondaryActionStyle())
        }
        .padding()
    }

    // MARK: Data

    private func loadRegisteredVinyl() async {
        // The record PricingView just saved.
        guard registrationData.registeredVinyl == nil else {
            isLoading = false
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            if let tagHash = registrationData.nfcTagHash {
                registrationData.registeredVinyl = try await dbManager.checkNFCTagRegistration(tagHash: tagHash)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func writeTag(for vinyl: VinylEntry) {
        guard let tagHash = vinyl.nfcTagHash else { return }
        isWritingTag = true
        errorMessage = nil
        Task {
            do {
                try await nfcManager.writeURL(SpinTag.url(for: tagHash), to: tagHash)
                tagWritten = true
            } catch {
                errorMessage = "Couldn't write the Spin Tag: \(error.localizedDescription)"
            }
            isWritingTag = false
        }
    }
}
