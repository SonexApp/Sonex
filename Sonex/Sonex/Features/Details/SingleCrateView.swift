//
//  SingleCrateView.swift
//  Sonex
//
//  Created by Assistant on 4/15/26.
//

import SwiftUI
import SonexShared

// MARK: - Constants

/// Shared look for crate stacks (your crates and public crates from Discover).
enum CrateStack {
    /// How many cards are visible in the back-stack peek
    static let visibleBackCount = 3
    /// The base card dimensions (front card)
    static let cardSize: CGFloat = 260
    /// Vertical offset step between stacked cards (peeking upward)
    static let peekOffset: CGFloat = 18
    /// Horizontal rotation tilt step (alternating sides for organic feel)
    static let tiltStep: Double = 3.5
    /// Scale step per depth level
    static let scaleStep: CGFloat = 0.06
    /// Corner radius of each card (shared sleeve look)
    static let cornerRadius: CGFloat = CoverStyle.cornerRadius
}

// MARK: - View modes

private enum ViewMode: CaseIterable {
    case stack         // Default card stack view
    case spines        // Records on a shelf, spine out (SNX-101)
    case scatter       // Covers spread across the screen (Nov 21)
    case grid          // Grid selection mode

    var icon: String {
        switch self {
        case .stack:   return "square.stack"
        case .spines:  return "books.vertical"
        case .scatter: return "rectangle.on.rectangle.angled"
        case .grid:    return "checkmark.circle"
        }
    }

    var label: String {
        switch self {
        case .stack:   return "Stack"
        case .spines:  return "Spines"
        case .scatter: return "Scatter"
        case .grid:    return "Select"
        }
    }
}

// MARK: - Animation phases

private enum FlipPhase {
    case idle          // Nothing happening
    case animating     // Card is animating to the back
}

// MARK: - View

struct SingleCrateView: View {
    let crate: CrateWithCount

    // MARK: State

    @State private var vinylEntries: [VinylEntry] = []
    @State private var isLoading = true
    @State private var preloadedImages: [String: UIImage] = [:]

    @State private var flipPhase: FlipPhase = .idle
    @State private var dragOffset: CGFloat = 0
    /// VIS-33: sideways drag, only used to tilt the front sleeve.
    @State private var dragSideways: CGFloat = 0
    @State private var isDragging = false
    @State private var animatingCardOffset: CGFloat = 0
    @State private var animatingCardScale: CGFloat = 1.0
    @State private var animatingCardRotation: Double = 0.0

    @State private var showingAlbumDetails = false
    @State private var selectedVinyl: VinylEntry?

    // Selection mode state
    @State private var viewMode: ViewMode = .stack
    @State private var selectedVinyls: Set<String> = []
    @State private var showingCrateSelection = false
    @State private var showingSettings = false
    @State private var showingDeleteConfirmation = false
    @State private var deleteError: String?
    @State private var showingDeleteError = false

    // Scatter mode: covers the user has pushed around, and stacking order.
    @State private var scatterOffsets: [String: CGSize] = [:]
    @State private var scatterDrag: (id: String, offset: CGSize)?
    @State private var scatterZ: [String: Double] = [:]
    @State private var scatterTop: Double = 0

    /// Lets each cover fly between Stack, Select and Scatter.
    @Namespace private var coverSpace

    @State private var dbManager = SonexDBManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Drag threshold to trigger a flip
    private let dragThreshold: CGFloat = 80
    
    // Protected crates that cannot be deleted
    private var isProtectedCrate: Bool {
        ["Unsorted", "For Sale", "Wishlist"].contains(crate.name)
    }

    // MARK: Body

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()

                contentView
            }
            .navigationTitle(crate.name)
            .navigationBarTitleDisplayMode(viewMode == .stack ? .large : .inline)
            .toolbar {
                if viewMode == .stack && !isProtectedCrate {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            showingSettings = true
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(Color.sonexMilk)
                        }
                        .accessibilityLabel("Crate settings")
                    }
                }
            }
            // VIS-32: the layout switcher sits at the bottom centre, in thumb
            // reach (the dock is hidden on this screen), with Move above it.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isLoading && !vinylEntries.isEmpty {
                    VStack(spacing: 12) {
                        if viewMode == .grid && !selectedVinyls.isEmpty {
                            Button("Move \(selectedVinyls.count) record\(selectedVinyls.count == 1 ? "" : "s")") {
                                showingCrateSelection = true
                            }
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(Color.sonexEspresso)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal, 24)
                        }
                        CrateLayoutSwitcher(modes: availableModes,
                                            selection: Binding(get: { viewMode }, set: { setViewMode($0) }))
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .hidesDock()
        .task { await loadVinylEntries() }
        // BUG-14: drop a deleted record from the stack immediately, then reload.
        .onReceive(NotificationCenter.default.publisher(for: .collectionDidChange)) { note in
            if let id = (note.object as? [String: String])?["vinylId"] {
                vinylEntries.removeAll { $0.id == id }
            }
            Task { await loadVinylEntries() }
        }
        .sheet(isPresented: $showingAlbumDetails) {
            if let vinyl = selectedVinyl {
                AlbumDetailsView(vinyl: vinyl)
            }
        }
        .sheet(isPresented: $showingCrateSelection) {
            CrateSelectionView(
                selectedVinyls: Array(selectedVinyls),
                currentCrateId: crate.id,
                onMove: { toCrateId in
                    Task {
                        await moveSelectedVinyls(to: toCrateId)
                    }
                }
            )
        }
        .confirmationDialog("Crate Settings", isPresented: $showingSettings) {
            Button("Delete Crate", role: .destructive) {
                showingDeleteConfirmation = true
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose an action for this crate.")
        }
        .alert("Delete Crate", isPresented: $showingDeleteConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task {
                    await deleteCrate()
                }
            }
        } message: {
            Text("Are you sure you want to delete \"\(crate.name)\"? All records will be moved to your Unsorted crate.")
        }
        .alert("Delete Error", isPresented: $showingDeleteError) {
            Button("OK") {}
        } message: {
            Text(deleteError ?? "An unknown error occurred while deleting the crate.")
        }
    }

    // MARK: - Content Views
    
    @ViewBuilder
    private var contentView: some View {
        if isLoading {
            loadingView
        } else if vinylEntries.isEmpty {
            emptyStateView
        } else {
            mainContent
        }
    }
    
    private var shouldShowSelectButton: Bool {
        crate.name != "For Sale" && crate.name != "Wishlist"
    }

    /// For Sale and Wishlist records can't be moved, so they have no Select.
    private var availableModes: [ViewMode] {
        shouldShowSelectButton ? ViewMode.allCases : ViewMode.allCases.filter { $0 != .grid }
    }

    // MARK: - Main content

    @ViewBuilder
    private var mainContent: some View {
        // No container transition: each cover carries a matched geometry
        // effect, so switching modes moves the covers themselves.
        Group {
            switch viewMode {
            case .stack:   stackView
            case .spines:
                CrateSpinesView(entries: vinylEntries, images: preloadedImages,
                                isWishlistCrate: isWishlistCrate, coverSpace: coverSpace) { vinyl in
                    selectedVinyl = vinyl
                    showingAlbumDetails = true
                }
            case .grid:    gridView
            case .scatter: scatterView
            }
        }
    }
    
    // MARK: - Stack view (original)
    
    @ViewBuilder
    private var stackView: some View {
        VStack(spacing: 32) {
            Spacer()

            // ── Crate stack ──────────────────────────────────────────────────
            ZStack {
                // Back cards (index 1…N), rendered back-to-front
                ForEach(backIndices, id: \.self) { depth in
                    backCard(depth: depth)
                }

                // Front card
                frontCard
            }
            // Reserve enough height for the tallest peek offset
            .frame(
                width: CrateStack.cardSize + 60,
                height: CrateStack.cardSize + CGFloat(CrateStack.visibleBackCount) * CrateStack.peekOffset + 60
            )

            // ── Album info ───────────────────────────────────────────────────
            if let front = vinylEntries.first {
                albumInfoView(for: front)
                    .opacity(flipPhase == .idle ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.2), value: flipPhase)
            }

            // ── Swipe hint ───────────────────────────────────────────────────
            Label("Swipe down to flip", systemImage: "hand.draw")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.35))

            Spacer()
        }
        .padding(.horizontal, 24)
    }
    
    // MARK: - Grid view (selection mode)
    
    @ViewBuilder
    private var gridView: some View {
        VStack(spacing: 0) {
            // Selection info header
            if !selectedVinyls.isEmpty {
                HStack {
                    Text("\(selectedVinyls.count) selected")
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexAccent)
                    
                    Spacer()
                    
                    Button("Select All") {
                        selectAllVinyls()
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    .opacity(selectedVinyls.count == vinylEntries.count ? 0 : 1)
                    
                    Button("Clear") {
                        clearAllSelections()
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    .padding(.leading, 16)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(Color.sonexEspresso.opacity(0.2))
            }
            
            // Grid content
            if vinylEntries.isEmpty {
                Spacer()
                VStack(spacing: 16) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 60))
                        .foregroundStyle(Color.sonexMilk.opacity(0.3))
                    Text("No records to select")
                        .font(.title3)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 16),
                        GridItem(.flexible(), spacing: 16)
                    ], spacing: 16) {
                        ForEach(vinylEntries, id: \.id) { vinyl in
                            gridCard(for: vinyl)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                    .padding(.bottom, 24)
                }
            }
        }
    }
    
    private func selectAllVinyls() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            selectedVinyls = Set(vinylEntries.map(\.id))
        }
    }
    
    private func clearAllSelections() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            selectedVinyls.removeAll()
        }
    }
    
    @ViewBuilder
    private func gridCard(for vinyl: VinylEntry) -> some View {
        ZStack {
            // Card background
            if let url = vinyl.coverArtUrl, let img = preloadedImages[url] {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(1, contentMode: .fill)
                    .clipped()
            } else {
                placeholderFace
                    .aspectRatio(1, contentMode: .fit)
            }

            // Stickers sit top-left; the selection circle is top-right.
            VStack {
                HStack {
                    CoverStickers(vinyl: vinyl, isWishlisted: isWishlistCrate, size: 28)
                    Spacer()
                }
                Spacer()
            }
            .padding(10)
            
            // Selection overlay
            if selectedVinyls.contains(vinyl.id) {
                Rectangle()
                    .fill(Color.sonexEspresso.opacity(0.4))
                
                VStack {
                    HStack {
                        Spacer()
                        Circle()
                            .fill(Color.sonexAccent)
                            .frame(width: 28, height: 28)
                            .overlay {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(Color.sonexEspresso)
                            }
                    }
                    .padding(12)
                    Spacer()
                }
            } else {
                VStack {
                    HStack {
                        Spacer()
                        Circle()
                            .strokeBorder(Color.sonexMilk.opacity(0.6), lineWidth: 2)
                            .frame(width: 28, height: 28)
                    }
                    .padding(12)
                    Spacer()
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: CrateStack.cornerRadius))
        .matchedGeometryEffect(id: vinyl.id, in: coverSpace)
        .overlay(
            RoundedRectangle(cornerRadius: CrateStack.cornerRadius)
                .strokeBorder(
                    selectedVinyls.contains(vinyl.id) ? Color.sonexAccent.opacity(0.6) : Color.sonexMilk.opacity(0.08),
                    lineWidth: selectedVinyls.contains(vinyl.id) ? 2 : 1
                )
        )
        .onTapGesture {
            toggleSelection(for: vinyl.id)
        }
        .scaleEffect(selectedVinyls.contains(vinyl.id) ? 0.95 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selectedVinyls.contains(vinyl.id))
    }

    // MARK: - Scatter view (Nov 21)

    /// Every cover spread across the screen like records dumped on a table.
    /// Covers can be pushed aside (drag) to dig through; tap opens Album Details.
    @ViewBuilder
    private var scatterView: some View {
        GeometryReader { geo in
            let layout = ScatterLayout(ids: vinylEntries.map(\.id), in: geo.size)
            ZStack {
                ForEach(vinylEntries, id: \.id) { vinyl in
                    let spot = layout.spots[vinyl.id] ?? ScatterLayout.Spot(center: .zero, rotation: 0, z: 0)
                    let pushed = scatterOffsets[vinyl.id] ?? .zero
                    let live = scatterDrag?.id == vinyl.id ? scatterDrag!.offset : .zero

                    // VIS-33: thin sleeves here; the pile is big, so a small shadow.
                    SleeveView(depth: 3, shadowRadius: 5) {
                        cardFace(vinyl: vinyl, isInteractive: true, stickerSize: max(18, layout.side / 5))
                    }
                        .frame(width: layout.side, height: layout.side)
                        .matchedGeometryEffect(id: vinyl.id, in: coverSpace)
                        .rotationEffect(.degrees(spot.rotation))
                        .scaleEffect(scatterDrag?.id == vinyl.id ? 1.08 : 1)
                        .position(x: spot.center.x + pushed.width + live.width,
                                  y: spot.center.y + pushed.height + live.height)
                        .zIndex(scatterZ[vinyl.id] ?? spot.z)
                        .onTapGesture {
                            selectedVinyl = vinyl
                            showingAlbumDetails = true
                        }
                        .gesture(
                            DragGesture(minimumDistance: 6)
                                .onChanged { value in
                                    if scatterDrag?.id != vinyl.id {
                                        scatterTop += 1
                                        scatterZ[vinyl.id] = 10_000 + scatterTop
                                    }
                                    scatterDrag = (vinyl.id, value.translation)
                                }
                                .onEnded { value in
                                    var total = pushed
                                    total.width += value.translation.width
                                    total.height += value.translation.height
                                    scatterOffsets[vinyl.id] = total
                                    scatterDrag = nil
                                }
                        )
                        .accessibilityElement()
                        .accessibilityLabel("\(vinyl.title) by \(vinyl.artist)")
                        .accessibilityAddTraits(.isButton)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 16)
        .overlay(alignment: .bottom) {
            Text("Drag covers aside to dig · tap to open")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.45))
                .padding(.bottom, 4)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Back cards

    /// Indices into vinylEntries for the peeking back cards (1, 2, 3 …)
    private var backIndices: [Int] {
        let count = vinylEntries.count - 1
        return count > 0 ? Array(1...count).reversed() : []
    }

    @ViewBuilder
    private func backCard(depth: Int) -> some View {
        // Records deeper than the visible peek wait, hidden, behind the last
        // visible one (they used to keep shrinking past zero scale in big
        // crates). They stay in the view so every cover can still fly
        // between layouts.
        let isVisible = depth <= CrateStack.visibleBackCount
        let level = min(depth, CrateStack.visibleBackCount)
        let scale = 1.0 - CGFloat(level) * CrateStack.scaleStep
        let yOff = -CGFloat(level) * CrateStack.peekOffset

        SleeveView(shadowRadius: isVisible ? 6 : 0) {
            cardFace(vinyl: vinylEntries[depth], isInteractive: false)
        }
            .frame(width: CrateStack.cardSize, height: CrateStack.cardSize)
            .matchedGeometryEffect(id: vinylEntries[depth].id, in: coverSpace)
            .scaleEffect(scale)
            .offset(y: yOff)
            .opacity(isVisible ? 1 : 0)
            .zIndex(Double(-depth))
    }

    // MARK: - Front card

    @ViewBuilder
    private var frontCard: some View {
        guard let front = vinylEntries.first else { return AnyView(EmptyView()).asAnyView() }

        let scaleValue: CGFloat = {
            switch flipPhase {
            case .animating:  return animatingCardScale
            default:          return isDragging ? (1.0 - dragOffset / 600) : 1.0
            }
        }()

        let yOffset: CGFloat = {
            switch flipPhase {
            case .animating:  return animatingCardOffset
            default:          return isDragging ? dragOffset : 0
            }
        }()

        let rotation: Double = {
            switch flipPhase {
            case .animating:  return animatingCardRotation
            default:          return 0
            }
        }()

        // VIS-33: the sleeve leans with the drag (none with Reduce Motion).
        let tilt: (x: Double, y: Double) = (isDragging && !reduceMotion)
            ? (x: -Double(min(dragOffset / 8, 18)), y: Double(max(-14, min(14, dragSideways / 10))))
            : (x: 0, y: 0)

        return AnyView(
            SleeveView(depth: 2, shadowRadius: 16, tilt: tilt) {
                cardFace(vinyl: front, isInteractive: flipPhase == .idle)
            }
                .frame(width: CrateStack.cardSize, height: CrateStack.cardSize)
                .matchedGeometryEffect(id: front.id, in: coverSpace)
                .scaleEffect(scaleValue)
                .rotationEffect(.degrees(rotation))
                .offset(y: yOffset)
                .zIndex(flipPhase == .animating ? 5 : 10) // Lower z-index when animating to back
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: scaleValue)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: yOffset)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: rotation)
                // ── Drag gesture ──────────────────────────────────────────
                .gesture(
                    DragGesture()
                        .onChanged { val in
                            guard flipPhase == .idle else { return }
                            let dy = val.translation.height
                            if dy > 0 {
                                isDragging = true
                                dragOffset = dy
                                dragSideways = val.translation.width
                            }
                        }
                        .onEnded { val in
                            guard flipPhase == .idle else { return }
                            if val.translation.height > dragThreshold {
                                triggerFlip()
                            } else {
                                withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                                    dragOffset = 0
                                    dragSideways = 0
                                    isDragging = false
                                }
                            }
                        }
                )
                // ── Tap to view details ───────────────────────────────────
                .onTapGesture {
                    guard flipPhase == .idle else { return }
                    selectedVinyl = front
                    showingAlbumDetails = true
                }
        )
    }

    // MARK: - Card face

    @ViewBuilder
    private func cardFace(vinyl: VinylEntry, isInteractive: Bool, stickerSize: CGFloat = 40) -> some View {
        ZStack {
            if let url = vinyl.coverArtUrl, let img = preloadedImages[url] {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .clipped()
            } else {
                placeholderFace
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: CrateStack.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: CrateStack.cornerRadius)
                .strokeBorder(Color.sonexMilk.opacity(0.08), lineWidth: 1)
        )
        .coverStickers(CoverStickers(vinyl: vinyl, isWishlisted: isWishlistCrate, size: stickerSize),
                       inset: stickerSize / 4)
    }

    /// Everything in the Wishlist crate is, by definition, wishlisted.
    private var isWishlistCrate: Bool { crate.name == "Wishlist" }

    @ViewBuilder
    private var placeholderFace: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [Color.sonexSurfaceElevated.opacity(0.35), Color.sonexSurfaceElevated.opacity(0.15)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                Image(systemName: "music.note")
                    .font(.system(size: 44, weight: .thin))
                    .foregroundStyle(Color.sonexMilk.opacity(0.4))
            }
    }

    // MARK: - Album info

    @ViewBuilder
    private func albumInfoView(for vinyl: VinylEntry) -> some View {
        VStack(spacing: 6) {
            Text(vinyl.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.sonexMilk)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            Text(vinyl.artist)
                .font(.subheadline)
                .foregroundStyle(Color.sonexAccent)

            if let year = vinyl.year {
                Text(String(year))
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.5))
            }
        }
    }

    // MARK: - Loading / empty

    @ViewBuilder
    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexAccent))
                .scaleEffect(1.5)
            Text("Loading records…")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.6))
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
        VStack(spacing: 24) {
            Image(systemName: "music.note.house")
                .font(.system(size: 60))
                .foregroundStyle(Color.sonexAccent)
            VStack(spacing: 8) {
                Text("No Records Found")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk)
                Text("This crate doesn't contain any records yet.")
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
    }

    // MARK: - View mode management
    
    private func setViewMode(_ mode: ViewMode) {
        guard mode != viewMode, flipPhase == .idle else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.82)) {
            if viewMode == .grid { selectedVinyls.removeAll() }
            if mode == .scatter { scatterOffsets = [:]; scatterZ = [:] }   // fresh spread each time
            viewMode = mode
        }
    }
    
    private func toggleSelection(for vinylId: String) {
        let impact = UIImpactFeedbackGenerator(style: .light)
        impact.impactOccurred()
        
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            if selectedVinyls.contains(vinylId) {
                selectedVinyls.remove(vinylId)
            } else {
                selectedVinyls.insert(vinylId)
            }
        }
    }
    
    // MARK: - Vinyl moving
    
    private func moveSelectedVinyls(to crateId: String) async {
        let vinylsToMove = Array(selectedVinyls)
        
        do {
            // Use the new bulk move function
            try await dbManager.moveVinyls(
                entryIds: vinylsToMove,
                fromCrate: crate.id,
                toCrate: crateId
            )
            
            // Success: reset selection and reload
            await MainActor.run {
                selectedVinyls.removeAll()
                viewMode = .stack
                showingCrateSelection = false
            }
            
            // Reload vinyl entries to reflect the changes
            await loadVinylEntries()
            
        } catch {
            print("Failed to move vinyls: \(error)")
            
            // Reset UI state even on error
            await MainActor.run {
                selectedVinyls.removeAll()
                viewMode = .stack
                showingCrateSelection = false
            }
        }
    }
    
    // MARK: - Crate deletion
    
    private func deleteCrate() async {
        do {
            // First, get all vinyl entries in this crate
            let allVinyls = vinylEntries.map(\.id)
            
            // If there are vinyls in this crate, move them to Unsorted
            if !allVinyls.isEmpty {
                let unsortedCrateId = try await dbManager.resolveUnsortedCrateId()
                try await dbManager.moveVinyls(
                    entryIds: allVinyls,
                    fromCrate: crate.id,
                    toCrate: unsortedCrateId
                )
            }
            
            // Then delete the crate itself
            try await dbManager.deleteCrate(crateId: crate.id)
            
            // Dismiss the view since the crate no longer exists
            await MainActor.run {
                dismiss()
            }
            
        } catch {
            print("Failed to delete crate: \(error)")
            await MainActor.run {
                deleteError = error.localizedDescription
                showingDeleteError = true
            }
        }
    }

    // MARK: - Flip animation sequence

    /// Quick flip animation that moves the front card to the back position
    /// while the new front card naturally slides up from behind
    private func triggerFlip() {
        guard vinylEntries.count > 1, flipPhase == .idle else { return }

        // Start the animation phase
        flipPhase = .animating
        
        // Reset drag state
        dragOffset = 0
        dragSideways = 0
        isDragging = false
        
        // Calculate the target position for the front card to move to the back
        let backDepth = min(vinylEntries.count - 1, CrateStack.visibleBackCount)
        let targetScale = 1.0 - CGFloat(backDepth) * CrateStack.scaleStep
        let targetOffset = -CGFloat(backDepth) * CrateStack.peekOffset
        let targetRotation = Double(backDepth) * CrateStack.tiltStep * (backDepth % 2 == 0 ? 1.0 : -1.0)
        
        // Quick animation to the back position
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            animatingCardScale = targetScale
            animatingCardOffset = targetOffset
            animatingCardRotation = targetRotation
        }
        
        // After animation completes, update the data model and reset animation state
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            // Move front album to back (no animation on data mutation itself)
            let front = vinylEntries.removeFirst()
            vinylEntries.append(front)
            
            // Reset animation state
            animatingCardScale = 1.0
            animatingCardOffset = 0
            animatingCardRotation = 0
            flipPhase = .idle
        }
    }

    // MARK: - Data loading

    private func loadVinylEntries() async {
        do {
            let entries = try await dbManager.fetchVinylEntries(inCrate: crate.id)
            await MainActor.run {
                self.vinylEntries = entries
                self.isLoading = false
            }
            await preloadImages()
        } catch {
            print("Failed to load vinyl entries for crate: \(error)")
            await MainActor.run {
                self.vinylEntries = []
                self.isLoading = false
            }
        }
    }

    /// BUG-33: covers fill in as each one is ready instead of after the whole
    /// crate. In-memory covers show immediately; the rest load front of the
    /// stack first (the cache caps parallel downloads and puts these ahead
    /// of background prefetches).
    private func preloadImages() async {
        let urls = vinylEntries.compactMap(\.coverArtUrl).filter { !$0.isEmpty }
        guard !urls.isEmpty else { return }

        var ready = preloadedImages
        for url in urls where ready[url] == nil {
            ready[url] = ImageCacheManager.shared.memoryImage(for: url)
        }
        preloadedImages = ready

        let pending = urls.filter { preloadedImages[$0] == nil }
        await withTaskGroup(of: (String, UIImage?).self) { group in
            for url in pending {
                group.addTask { (url, await ImageCacheManager.shared.image(for: url)) }
            }
            for await (url, img) in group {
                if let img { preloadedImages[url] = img }
            }
        }
    }


}

// MARK: - AnyView helper (avoids erasing return type warnings)

private extension View {
    func asAnyView() -> AnyView { AnyView(self) }
}

// MARK: - Layout switcher (VIS-32)

/// Compact capsule segmented control (icon over label) pinned at the bottom
/// centre of the crate. Falls back to icons only when large text won't fit.
private struct CrateLayoutSwitcher: View {
    let modes: [ViewMode]
    @Binding var selection: ViewMode

    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            segments(showLabels: true)
            segments(showLabels: false)
        }
        .padding(.horizontal, 16)
    }

    private func segments(showLabels: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(modes, id: \.self) { mode in
                let isOn = mode == selection
                Button {
                    selection = mode
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 17, weight: .semibold))
                        if showLabels {
                            Text(mode.label)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(isOn ? Color.sonexEspresso : Color.sonexMilk)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 56, minHeight: 48)
                    .background {
                        if isOn {
                            Capsule()
                                .fill(Color.sonexAccent)
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.label)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.sonexEspresso.opacity(0.85), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.sonexMilk.opacity(0.15), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Crate layout")
    }
}

// MARK: - Scatter layout

/// Deterministic "dumped on a table" positions: a jittered grid so covers
/// spread evenly, shuffled and tilted from each record's ID, so the same
/// crate scatters the same way until the user pushes covers around.
private struct ScatterLayout {
    struct Spot { let center: CGPoint; let rotation: Double; let z: Double }

    let side: CGFloat
    let spots: [String: Spot]

    init(ids: [String], in size: CGSize) {
        let n = max(ids.count, 1)
        let area = max(size.width * size.height, 1)
        // Cover size: generous for small crates, overlapping for big ones.
        side = min(150, max(64, (area / CGFloat(n)).squareRoot() * 1.05))

        let usable = CGSize(width: max(size.width - side, 1), height: max(size.height - side, 1))
        let cols = max(1, Int((Double(n) * Double(usable.width / usable.height)).squareRoot().rounded(.up)))
        let rows = max(1, Int((Double(n) / Double(cols)).rounded(.up)))
        let cell = CGSize(width: usable.width / CGFloat(cols), height: usable.height / CGFloat(rows))

        // Shuffle which record lands in which cell, stably.
        let order = ids.sorted { Self.hash($0, salt: 7) < Self.hash($1, salt: 7) }
        var result: [String: Spot] = [:]
        for (index, id) in order.enumerated() {
            let col = index % cols, row = index / cols
            let jx = (Self.unit(id, salt: 1) - 0.5) * cell.width * 0.7
            let jy = (Self.unit(id, salt: 2) - 0.5) * cell.height * 0.7
            let center = CGPoint(x: side / 2 + (CGFloat(col) + 0.5) * cell.width + jx,
                                 y: side / 2 + (CGFloat(row) + 0.5) * cell.height + jy)
            result[id] = Spot(center: center,
                              rotation: (Self.unit(id, salt: 3) - 0.5) * 36,
                              z: Self.unit(id, salt: 4) * 1000)
        }
        spots = result
    }

    /// FNV-1a: stable across launches (unlike `hashValue`, see BUG-20).
    private static func hash(_ s: String, salt: UInt64) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325 ^ salt
        for byte in s.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return h
    }

    private static func unit(_ s: String, salt: UInt64) -> CGFloat {
        CGFloat(hash(s, salt: salt) % 10_000) / 10_000
    }
}
