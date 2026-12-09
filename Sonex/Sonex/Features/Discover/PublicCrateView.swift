//
//  PublicCrateView.swift
//  Sonex
//
//  A crate linked from a Discover post, shown as a crate stack like your own
//  crates (owner request, Nov 21): the front cover with its grades and
//  price, and Make Offer to contact the seller. Swipe down for the next
//  record, up for the previous one; tap the cover for Album Details.
//
//  SNX-98: also opens another user's For Sale crate (`.listing`, same as
//  Discover) and their Wishlist crate (`.wishlist`), where each record says
//  whether the viewer owns it (Offer to sell, SNX-99), already wants it, or
//  can add it to their own Wishlist.
//

import SwiftUI
import SonexShared

struct PublicCrateView: View {
    enum Mode {
        /// Records for sale: grades, price, Make Offer.
        case listing
        /// Someone's Wishlist: ownership badges and actions (SNX-98a).
        case wishlist
    }

    let crate: Crate
    var mode: Mode = .listing

    @State private var entries: [VinylEntry] = []
    @State private var isLoading = true
    @State private var currentUserId: String?
    /// Viewer's wishlist (album match keys), to sticker albums they're looking for.
    @State private var wishlistKeys: Set<String> = []
    @State private var dragY: CGFloat = 0
    @State private var position = 0           // 1-based counter shown under the stack
    @State private var offerRecord: VinylEntry?
    @State private var detailsRecord: VinylEntry?
    @State private var loadError: String?
    // SNX-98a: the viewer's own records, to badge the Wishlist.
    /// nil when it couldn't load: then no badges or actions are shown.
    @State private var viewerIndex: ViewerRecordIndex?
    @State private var offerToSellRecord: VinylEntry?
    @State private var offeredRecordIds: Set<String> = []
    @State private var addingRecordId: String?
    @State private var actionError: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The signed-in user owns this crate: no offers on your own records.
    private var isOwner: Bool {
        guard let currentUserId else { return false }
        return crate.owner_id == currentUserId
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                if isLoading {
                    ProgressView("Loading crate…")
                        .tint(Color.sonexAccent)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                } else if entries.isEmpty {
                    ContentUnavailableView("This crate is empty", systemImage: "music.note.house",
                                           description: Text(loadError ?? "No records have been added to this crate yet."))
                        .foregroundStyle(Color.sonexMilk)
                } else {
                    ScrollView {
                        VStack(spacing: 24) {
                            deck
                            if let front = entries.first { infoPanel(for: front) }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                    }
                }
            }
            .navigationTitle(crate.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Color.sonexMilk)
                }
            }
        }
        .sheet(item: $offerRecord) { record in
            MakeOfferView(targetRecord: record)
        }
        .sheet(item: $detailsRecord) { record in
            AlbumDetailsView(vinyl: record)
        }
        .sheet(item: $offerToSellRecord) { record in
            OfferToSellSheet(wanted: record, buyerId: crate.owner_id ?? record.ownerId,
                             myCopies: WishlistMatch.matches(for: record, in: viewerIndex?.owned ?? [])) { _ in
                offeredRecordIds.insert(record.id)
            }
        }
        .errorAlert($actionError)
        .task { await loadData() }
    }

    // MARK: - Stack

    private var deck: some View {
        let depth = min(entries.count - 1, CrateStack.visibleBackCount)
        return ZStack {
            if depth > 0 {
                ForEach((1...depth).reversed(), id: \.self) { level in
                    cover(entries[level])
                        .scaleEffect(1 - CGFloat(level) * CrateStack.scaleStep)
                        .offset(y: -CGFloat(level) * CrateStack.peekOffset)
                }
            }
            if let front = entries.first {
                cover(front)
                    .shadow(color: .black.opacity(0.45), radius: 18, x: 0, y: 10)
                    .offset(y: dragY)
                    .scaleEffect(1 - abs(dragY) / 900)
                    .onTapGesture { detailsRecord = front }
                    .gesture(
                        DragGesture()
                            .onChanged { dragY = $0.translation.height }
                            .onEnded { value in
                                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
                                    if value.translation.height > 80 { advance(by: 1) }
                                    else if value.translation.height < -80 { advance(by: -1) }
                                    dragY = 0
                                }
                            }
                    )
                    .accessibilityLabel("\(front.title) by \(front.artist)")
                    .accessibilityHint("Opens album details. Swipe down for the next record.")
                    .accessibilityAction(named: "Next record") { withAnimation(reduceMotion ? nil : .default) { advance(by: 1) } }
                    .accessibilityAction(named: "Previous record") { withAnimation(reduceMotion ? nil : .default) { advance(by: -1) } }
            }
        }
        .frame(height: CrateStack.cardSize + CGFloat(CrateStack.visibleBackCount) * CrateStack.peekOffset + 20,
               alignment: .bottom)
    }

    private func cover(_ vinyl: VinylEntry) -> some View {
        CoverImage(url: vinyl.coverArtUrl) { phase in
            if case .success(let image) = phase {
                image.resizable().aspectRatio(1, contentMode: .fill)
            } else {
                Rectangle()
                    .fill(Color.sonexSurfaceElevated.opacity(0.35))
                    .overlay(Image(systemName: "music.note").font(.largeTitle).foregroundStyle(Color.sonexMilk.opacity(0.4)))
            }
        }
        .frame(width: CrateStack.cardSize, height: CrateStack.cardSize)
        .clipShape(RoundedRectangle(cornerRadius: CrateStack.cornerRadius))
        .coverStickers(CoverStickers(vinyl: vinyl,
                                     isWishlisted: mode == .listing && !isOwner && wishlistKeys.contains(vinyl.albumMatchKey),
                                     size: 36), inset: 9)
    }

    /// Moves the stack forward (+1) or back (-1), wrapping around.
    private func advance(by step: Int) {
        guard entries.count > 1 else { return }
        if step > 0 {
            entries.append(entries.removeFirst())
            position = position % entries.count + 1
        } else {
            entries.insert(entries.removeLast(), at: 0)
            position = position == 1 ? entries.count : position - 1
        }
    }

    // MARK: - Info under the stack

    private func infoPanel(for vinyl: VinylEntry) -> some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text(vinyl.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text([vinyl.artist, vinyl.year.map { String($0) }].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexAccent)
            }

            if mode == .wishlist {
                if !isOwner, let viewerIndex { wishlistActions(for: vinyl, index: viewerIndex) }
            } else {
                HStack(spacing: 8) {
                    gradeChip("Media", vinyl.mediaGrade)
                    gradeChip("Sleeve", vinyl.sleeveGrade)
                    priceChip(vinyl)
                }

                if let notes = vinyl.gradeNotes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.65))
                        .multilineTextAlignment(.center)
                }
            }

            if mode == .listing && !isOwner && vinyl.forSale {
                Button { offerRecord = vinyl } label: {
                    Label("Make Offer", systemImage: "arrow.left.arrow.right")
                        .font(.headline)
                        .foregroundStyle(Color.sonexEspresso)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 12))
                }
            }

            if entries.count > 1 {
                Label("\(position) of \(entries.count) · swipe down for the next record", systemImage: "hand.draw")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.4))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: vinyl.id)
    }

    // MARK: - Wishlist badges (SNX-98a)

    @ViewBuilder
    private func wishlistActions(for vinyl: VinylEntry, index: ViewerRecordIndex) -> some View {
        switch index.status(of: vinyl) {
        case .youOwnThis:
            VStack(spacing: 10) {
                badge("You own this", systemImage: "checkmark.seal.fill", tint: .sonexAccent)
                if offeredRecordIds.contains(vinyl.id) {
                    Label("Offer sent. It's in Exchanges.", systemImage: "paperplane.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk.opacity(0.85))
                } else {
                    primaryButton("Offer to sell", systemImage: "tag.fill") { offerToSellRecord = vinyl }
                        .accessibilityHint("Offer them your copy of this record")
                }
            }
        case .onYourWishlist:
            badge("On your wishlist", systemImage: "heart.fill", tint: .sonexWarning)
        case .notOwned:
            Button {
                Task { await addToMyWishlist(vinyl) }
            } label: {
                HStack(spacing: 8) {
                    if addingRecordId == vinyl.id {
                        ProgressView().tint(Color.sonexAccent)
                    } else {
                        Image(systemName: "plus")
                    }
                    Text("Wishlist")
                }
                .font(.headline)
                .foregroundStyle(Color.sonexAccent)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .overlay(Capsule().strokeBorder(Color.sonexAccent.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .disabled(addingRecordId != nil)
            .accessibilityLabel("Add to your Wishlist")
        }
    }

    private func badge(_ text: String, systemImage: String, tint: Color) -> some View {
        Label(text, systemImage: systemImage)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(tint.opacity(0.15), in: Capsule())
    }

    private func primaryButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .foregroundStyle(Color.sonexEspresso)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func addToMyWishlist(_ vinyl: VinylEntry) async {
        addingRecordId = vinyl.id
        defer { addingRecordId = nil }
        do {
            let added = try await SonexDBManager.shared.addCopyToWishlist(vinyl)
            viewerIndex?.wishlist.append(added)
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func gradeChip(_ label: String, _ grade: VinylGrade?) -> some View {
        VStack(spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.sonexMilk.opacity(0.55))
            Text(grade?.rawValue ?? "—")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.sonexMilk)
        }
        .frame(minWidth: 64)
        .padding(.vertical, 8)
        .background(Color.sonexMilk.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private func priceChip(_ vinyl: VinylEntry) -> some View {
        let price: String? = vinyl.forSale ? vinyl.askingPrice.flatMap { $0 > 0 ? String(format: "$%.0f", $0) : nil } : nil
        return VStack(spacing: 2) {
            Text("PRICE")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.sonexMilk.opacity(0.55))
            Text(price ?? (vinyl.forSale ? "Ask" : "Not listed"))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(price != nil ? Color.sonexAccent : Color.sonexMilk.opacity(0.7))
        }
        .frame(minWidth: 80)
        .padding(.vertical, 8)
        .background(Color.sonexMilk.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Data

    private func loadData() async {
        let db = SonexDBManager.shared
        let crateId = crate.id
        async let entriesTask = db.fetchVinylEntries(inCrate: crateId)
        async let userIdTask = db.getCurrentSonexUserId()
        if mode == .wishlist {
            // Badges are a convenience: if they can't load, the stack still shows.
            viewerIndex = try? await db.fetchViewerRecordIndex()
        } else {
            wishlistKeys = await db.wishlistAlbumKeys()
        }
        do {
            let (loaded, userId) = try await (entriesTask, userIdTask)
            // SNX-82: a For Sale crate (Crate Drops) shows only records that
            // are still listed with a price.
            entries = mode == .listing && (crate.for_sale || crate.name == "For Sale")
                ? loaded.filter { $0.forSale && ($0.askingPrice ?? 0) > 0 }
                : loaded
            currentUserId = userId
            position = entries.isEmpty ? 0 : 1
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }
}
