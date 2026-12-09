//
//  AlbumDetailsView.swift
//  Sonex
//
//  Created by Assistant on 4/14/26.
//  Updated: 4/21/26 - Added camera functionality for updating cover art
//

import SwiftUI
import SonexShared

struct AlbumDetailsView: View {
    @State private var vinyl: VinylEntry
    @State private var dbManager = SonexDBManager.shared
    @State private var showingLocationEditor = false
    @State private var editedLocationNote: String = ""
    @State private var isUpdatingLocation = false
    @State private var showingGradeNotesEditor = false
    @State private var editedGradeNotes: String = ""
    @State private var isUpdatingGradeNotes = false
    @State private var showingEditionNotesEditor = false
    @State private var editedEditionNotes: String = ""
    @State private var isUpdatingEditionNotes = false
    @State private var showingCrateSelection = false
    @State private var showingPricingEditor = false
    @State private var vinylCrates: [Crate] = []
    @State private var isLoadingCrates = false
    @State private var showCameraView = false
    @State private var isUploadingImage = false
    @State private var uploadError: String?
    @State private var imageRefreshId = UUID() // Force AsyncImage refresh
    @State private var currentUser: SonexUser?
    @State private var vinylOwner: SonexUser?
    @State private var isLoadingOwner = false
    @State private var existsInUserCollection = false
    @State private var isCheckingUserCollection = false
    @State private var isAddingToWishlist = false
    @State private var showingDeleteConfirmation = false
    @State private var isDeletingRecord = false
    @State private var deleteError: String?
    /// Any other failed action on this screen (REQ-18).
    @State private var actionError: String?
    // Spin Tag add / remove (SNX-65)
    @State private var nfcManager = NFCManager()
    @State private var isLinkingTag = false
    @State private var showingRemoveTagConfirmation = false
    // Wishlist → collection (SNX-64)
    @State private var collectionRegistration = VinylRegistrationData()
    @State private var showingCollectionRegistration = false
    // Artifacts (Nov 21): the record's history, owner-only.
    @State private var artifacts: [Artifact] = []
    @State private var isLoadingArtifacts = false
    @State private var showingAddArtifact = false
    @State private var artifactPendingDelete: Artifact?
    @Environment(\.dismiss) private var dismiss
    
    @State private var showingMakeOffer = false

    // Front / back cover (SNX-102)
    @State private var showingBackCover = false
    @State private var coverTarget: CoverSide = .front
    /// "Photograph front and back": after the front is saved, ask for the back.
    @State private var photographingBoth = false
    // Scanned details (VIS-34)
    @State private var codesExpanded = false
    @State private var copiedCode: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum CoverSide { case front, back }

    init(vinyl: VinylEntry) {
        self._vinyl = State(initialValue: vinyl)
    }
    
    // Computed properties for convenience
    private var isCurrentUserOwner: Bool {
        guard let currentUser = currentUser else { return false }
        return vinyl.ownerId == currentUser.id
    }
    
    private var shouldShowOwnerControls: Bool {
        isCurrentUserOwner
    }
    
    private var isInWishlistCrate: Bool {
        vinylCrates.contains { $0.name == "Wishlist" }
    }

    /// Viewer's wishlist, used to mark someone else's copy of an album the
    /// viewer is looking for (SNX-67). Loaded only for records the viewer doesn't own.
    @State private var viewerWishlistKeys: Set<String> = []

    private var showsWishlistSticker: Bool {
        isInWishlistCrate || (!isCurrentUserOwner && viewerWishlistKeys.contains(vinyl.albumMatchKey))
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                
                ScrollView {
                    VStack(spacing: 24) {
                        albumArtworkSection

                        if needsCoverPhotos {
                            coverPhotosPrompt
                        }

                        // VIS-34: scanned details in labelled groups; empty
                        // fields and groups are hidden.
                        if !isCurrentUserOwner {
                            ownerSection
                        }
                        releaseSection
                        pressingSection
                        codesSection
                        if !isInWishlistCrate {
                            conditionSection
                            notesSection
                        }
                        
                        settingsSection

                        // SNX-87: someone else's listed record (e.g. from a
                        // tapped Spin Tag) can be offered on right here.
                        if currentUser != nil && !isCurrentUserOwner && vinyl.forSale && !isInWishlistCrate {
                            Button { showingMakeOffer = true } label: {
                                Label("Make Offer", systemImage: "arrow.left.arrow.right")
                                    .font(.headline)
                                    .foregroundStyle(Color.sonexEspresso)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 50)
                                    .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }

                        // Artifacts: owner only (the server shares them with
                        // the current owner alone); none for wishlist items.
                        if shouldShowOwnerControls && !isInWishlistCrate {
                            artifactsSection
                        }

                        // Danger zone last, below artifacts (owner request, Nov 21).
                        if shouldShowOwnerControls {
                            deleteSection
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Album Details")
            .navigationBarTitleDisplayMode(.inline)
//            .toolbar {
//                ToolbarItem(placement: .cancellationAction) {
//                    Button("Close") {
//                        dismiss()
//                    }
//                    .foregroundStyle(Color.sonexMilk)
//                }
//            }
        }
        .photoCaptureFlow(isPresented: $showCameraView, options: coverCaptureOptions) { image in
            let side = coverTarget
            Task { await uploadCover(image, side: side) }
        }
        .sheet(isPresented: $showingLocationEditor) {
            LocationNoteEditorView(
                locationNote: $editedLocationNote,
                vinylTitle: vinyl.title,
                isUpdating: $isUpdatingLocation,
                onSave: { newLocationNote in
                    Task { await updateLocationNote(newLocationNote) }
                }
            )
        }
        .sheet(isPresented: $showingGradeNotesEditor) {
            GradeNotesEditorView(
                gradeNotes: $editedGradeNotes,
                vinylTitle: vinyl.title,
                isUpdating: $isUpdatingGradeNotes,
                onSave: { newGradeNotes in
                    Task { await updateGradeNotes(newGradeNotes) }
                }
            )
        }
        .sheet(isPresented: $showingEditionNotesEditor) {
            EditionNotesEditorView(
                editionNotes: $editedEditionNotes,
                vinylTitle: vinyl.title,
                isUpdating: $isUpdatingEditionNotes,
                onSave: { newEditionNotes in
                    Task { await updateEditionNotes(newEditionNotes) }
                }
            )
        }
        .sheet(isPresented: $showingMakeOffer) {
            MakeOfferView(targetRecord: vinyl)
        }
        .sheet(isPresented: $showingAddArtifact) {
            AddArtifactSheet(vinyl: vinyl) { artifact in
                artifacts.append(artifact)
            }
        }
        .alert("Couldn't Delete Record", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("OK", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
        .errorAlert($uploadError, title: "Upload Error")
        .errorAlert($actionError)
        .confirmationDialog("Remove this Spin Tag?", isPresented: $showingRemoveTagConfirmation,
                            titleVisibility: .visible) {
            Button("Remove Tag", role: .destructive) { Task { await removeSpinTag() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The record stays in your collection. Tapping the tag won't open it anymore until you link a tag again.")
        }
        .sheet(isPresented: $showingCollectionRegistration, onDismiss: finishWishlistToCollection) {
            VinylRegistrationFlowView(
                registrationData: collectionRegistration,
                onComplete: { _ in showingCollectionRegistration = false },
                onCancel: { showingCollectionRegistration = false }
            )
        }
        .hidesDock()
        .onChange(of: vinyl.coverArtUrl) {
            imageRefreshId = UUID()   // force the cached image view to reload
        }
        .onChange(of: vinyl.backCoverUrl) {
            imageRefreshId = UUID()
        }
        .sensoryFeedback(.success, trigger: copiedCode) { _, new in new != nil }
        .task {
            await loadInitialData()
            if !isCurrentUserOwner {
                viewerWishlistKeys = await dbManager.wishlistAlbumKeys()
            }
            await generateSleeveIfNeeded()
        }
    }
    
    private var hasBackCover: Bool { !(vinyl.backCoverUrl ?? "").isEmpty }

    /// The owner can photograph covers (not for wishlist items).
    private var canEditCovers: Bool { shouldShowOwnerControls && !isInWishlistCrate }

    /// SNX-102: no real front photo yet (missing, or a generated sleeve).
    private var needsCoverPhotos: Bool {
        canEditCovers && !isUploadingImage &&
            ((vinyl.coverArtUrl ?? "").isEmpty || GeneratedSleeve.isGenerated(vinyl.coverArtUrl))
    }

    private var coverCaptureOptions: PhotoCaptureOptions {
        switch coverTarget {
        case .front:
            return PhotoCaptureOptions(title: "Front Cover", cameraHint: "Take a photo of the front cover", crop: .square)
        case .back:
            return PhotoCaptureOptions(
                title: "Back Cover", cameraHint: "Take a photo of the back cover", crop: .square,
                onRemove: hasBackCover ? { Task { await removeBackCover() } } : nil)
        }
    }

    private func captureCover(_ side: CoverSide, thenBack: Bool = false) {
        coverTarget = side
        photographingBoth = thenBack
        showCameraView = true
    }

    private func setShowingBack(_ back: Bool) {
        guard back != showingBackCover, hasBackCover || !back else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { showingBackCover = back }
    }

    @ViewBuilder
    private var albumArtworkSection: some View {
        let showsBack = showingBackCover && hasBackCover
        VStack(spacing: 16) {
            ZStack(alignment: .topTrailing) {
                // Disk-cached so the cover shows offline (SNX-30).
                CachedAsyncImageView(url: showsBack ? vinyl.backCoverUrl : vinyl.coverArtUrl) {
                    RoundedRectangle(cornerRadius: CoverStyle.cornerRadius)
                        .fill(Color.sonexSurfaceElevated.opacity(0.3))
                        .overlay {
                            Image(systemName: "music.note")
                                .font(.system(size: 40))
                                .foregroundStyle(Color.sonexMilk.opacity(0.5))
                        }
                }
                .scaledToFill()
                .frame(width: 350, height: 350)
                .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                .id(imageRefreshId) // Force refresh when ID changes
                .coverStickers(showsBack ? CoverStickers(isTagged: false, isForSale: false, isWishlisted: false)
                                         : CoverStickers(vinyl: vinyl, isWishlisted: showsWishlistSticker, size: 48),
                               inset: 12)
                .overlay {
                    // Loading overlay for upload
                    if isUploadingImage {
                        RoundedRectangle(cornerRadius: CoverStyle.cornerRadius)
                            .fill(Color.sonexEspresso.opacity(0.5))
                            .overlay(
                                VStack {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexMilk))
                                        .scaleEffect(1.2)
                                    Text("Uploading...")
                                        .font(.caption)
                                        .foregroundColor(Color.sonexMilk)
                                        .padding(.top, 8)
                                }
                            )
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(showsBack ? "Back cover" : "Front cover")
                .accessibilityAction(named: showsBack ? "Show front cover" : "Show back cover") {
                    setShowingBack(!showsBack)
                }

                // Camera: replaces the side on screen. Owner only, not for wishlist items.
                if canEditCovers {
                    Button {
                        captureCover(showsBack ? .back : .front)
                    } label: {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(Color.sonexMilk)
                            .frame(width: 32, height: 32)
                            .background(
                                Circle()
                                    .fill(Color.sonexEspresso.opacity(0.7))
                                    .overlay(Circle().stroke(Color.sonexMilk.opacity(0.3), lineWidth: 1))
                            )
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(showsBack ? "Replace back cover" : "Replace front cover")
                    .padding(.top, 2)
                    .padding(.trailing, 2)
                    .disabled(isUploadingImage)
                }
            }
            // SNX-102: swipe sideways between front and back.
            .simultaneousGesture(
                DragGesture(minimumDistance: 24).onEnded { value in
                    guard hasBackCover, abs(value.translation.width) > max(50, abs(value.translation.height) * 2) else { return }
                    setShowingBack(!showingBackCover)
                }
            )

            if hasBackCover {
                Picker("Cover side", selection: Binding(get: { showingBackCover }, set: { setShowingBack($0) })) {
                    Text("Front").tag(false)
                    Text("Back").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
            } else if canEditCovers && !needsCoverPhotos {
                Button {
                    captureCover(.back)
                } label: {
                    Label("Add back cover", systemImage: "camera")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.sonexAccent)
                        .frame(minHeight: 44)
                }
                .disabled(isUploadingImage)
            }

            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    Text(vinyl.title)
                        .font(.title2)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.sonexMilk)
                        .multilineTextAlignment(.center)
                    
                    // Hide grade display for wishlist items
                    if !isInWishlistCrate {
                        Text("\(vinyl.mediaGrade?.rawValue ?? "N/A")/\(vinyl.sleeveGrade?.rawValue ?? "N/A")")
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.sonexEspresso)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.sonexAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .accessibilityLabel("Grade: media \(vinyl.mediaGrade?.displayName ?? "not graded"), sleeve \(vinyl.sleeveGrade?.displayName ?? "not graded")")
                    }
                }
                
                Text(vinyl.artist)
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexAccent)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// SNX-102: the record has no real cover photo; the owner is asked for
    /// the front, then the back.
    private var coverPhotosPrompt: some View {
        SonexCard(title: "Cover photos") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Photograph this record's front and back covers")
                    .font(.headline)
                    .foregroundStyle(Color.sonexMilk)
                Text("Front first, then the back. They show in your crates and on the Spines shelf.")
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.8))
                Button {
                    captureCover(.front, thenBack: true)
                } label: {
                    Label("Photograph Covers", systemImage: "camera.fill")
                        .font(.headline)
                        .foregroundStyle(Color.sonexEspresso)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    // MARK: - Scanned details (VIS-34)

    /// Non-owners see whose copy this is.
    private var ownerSection: some View {
        detailCard("OWNER") {
            NavigationLink(destination: UserDetailsView(userId: vinyl.ownerId)) {
                HStack {
                    Text(vinylOwner?.displayName ?? vinylOwner?.username ?? "Unknown Owner")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.sonexMilk)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
            }
            .buttonStyle(.plain)
        }
    }

    private var releaseFields: [(String, String)] {
        nonEmpty([("ARTIST", vinyl.artist), ("TITLE", vinyl.title), ("LABEL", vinyl.label),
                  ("YEAR", vinyl.year.map(String.init)), ("FORMAT", vinyl.format)])
    }

    @ViewBuilder
    private var releaseSection: some View {
        let fields = releaseFields
        if !fields.isEmpty {
            detailCard("RELEASE") { fieldRows(fields) }
        }
    }

    @ViewBuilder
    private var pressingSection: some View {
        let fields = nonEmpty([("PRESSING", vinyl.pressing), ("EDITION", vinyl.releaseEdition.displayName)])
        let showsNotes = !isInWishlistCrate && (shouldShowOwnerControls || !(vinyl.editionNotes ?? "").isEmpty)
        if !fields.isEmpty || showsNotes {
            detailCard("PRESSING") {
                fieldRows(fields, dividerAfterLast: showsNotes)
                if showsNotes {
                    noteRow(title: "EDITION NOTES", value: vinyl.editionNotes,
                            placeholder: "Add notes about this specific edition or pressing") {
                        editedEditionNotes = vinyl.editionNotes ?? ""
                        showingEditionNotesEditor = true
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var codesSection: some View {
        let fields = nonEmpty([("CATALOG NUMBER", vinyl.catalogNumber), ("MATRIX", vinyl.matrixCode),
                               ("BARCODE", isInWishlistCrate ? nil : vinyl.barcode)])
        if !fields.isEmpty {
            detailCard("CODES") {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { codesExpanded.toggle() }
                } label: {
                    HStack {
                        Text(fields.map { $0.0.capitalized }.joined(separator: ", "))
                            .font(.subheadline)
                            .foregroundStyle(Color.sonexMilk)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.sonexAccent)
                            .rotationEffect(.degrees(codesExpanded ? 180 : 0))
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(codesExpanded ? "Hide codes" : "Show codes")
                .accessibilityAddTraits(.isHeader)

                if codesExpanded {
                    Divider().background(Color.sonexMilk.opacity(0.2)).padding(.horizontal, 16)
                    fieldRows(fields, copyable: true)
                }
            }
        }
    }

    @ViewBuilder
    private var conditionSection: some View {
        let fields = nonEmpty([("MEDIA GRADE", vinyl.mediaGrade.map { "\($0.rawValue) · \($0.displayName)" }),
                               ("SLEEVE GRADE", vinyl.sleeveGrade.map { "\($0.rawValue) · \($0.displayName)" })])
        let showsNotes = shouldShowOwnerControls || !(vinyl.gradeNotes ?? "").isEmpty
        if !fields.isEmpty || showsNotes {
            detailCard("CONDITION") {
                fieldRows(fields, dividerAfterLast: showsNotes)
                if showsNotes {
                    noteRow(title: "GRADE NOTES", value: vinyl.gradeNotes,
                            placeholder: "Add notes about the condition and grading of this record") {
                        editedGradeNotes = vinyl.gradeNotes ?? ""
                        showingGradeNotesEditor = true
                    }
                }
            }
        }
    }

    private func nonEmpty(_ fields: [(String, String?)]) -> [(String, String)] {
        fields.compactMap { title, value in
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return (title, value)
        }
    }

    private func detailCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            sectionHeader(title)
            VStack(spacing: 0) { content() }
                .background(Color.sonexMilk.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private func fieldRows(_ fields: [(String, String)], copyable: Bool = false, dividerAfterLast: Bool = false) -> some View {
        ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
            detailRow(title: field.0, value: field.1, isLast: index == fields.count - 1 && !dividerAfterLast,
                      copyable: copyable)
        }
    }

    /// Owner: tap to edit. Others: read only (only shown when filled in).
    @ViewBuilder
    private func noteRow(title: String, value: String?, placeholder: String, edit: @escaping () -> Void) -> some View {
        if shouldShowOwnerControls {
            Button(action: edit) {
                noteEditorRow(title: title, value: value, placeholder: placeholder)
            }
        } else {
            staticNoteRow(title: title, value: value, placeholder: "")
        }
    }

    @ViewBuilder
    private var notesSection: some View {
        let hasLocation = !(vinyl.locationNote ?? "").isEmpty
        if shouldShowOwnerControls || hasLocation {
            detailCard("NOTES") {
                noteRow(title: "LOCATION", value: vinyl.locationNote,
                        placeholder: "Location notes will help you find this record in your collection") {
                    editedLocationNote = vinyl.locationNote ?? ""
                    showingLocationEditor = true
                }
            }
        }
    }
    
    @ViewBuilder
    private var settingsSection: some View {
        VStack(spacing: 0) {
            sectionHeader("SETTINGS")
            
            VStack(spacing: 0) {
                if shouldShowOwnerControls {
                    // Owner view - show crate management
                    let primaryCrateName: String = {
                        if isLoadingCrates {
                            return "Loading..."
                        } else if let firstCrate = vinylCrates.first {
                            return firstCrate.name
                        } else {
                            return "No crate assigned"
                        }
                    }()
                    
                    if isInWishlistCrate {
                        // Static row for wishlist items - no crate movement allowed
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("STORED IN")
                                    .font(.caption2)
                                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                                Text(primaryCrateName)
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundStyle(Color.sonexMilk)
                            }
                            Spacer()
                            Text("Wishlist items")
                                .font(.caption)
                                .foregroundStyle(Color.sonexMilk.opacity(0.6))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color.sonexMilk.opacity(0.1))
                    } else {
                        settingsRow(title: "STORED IN", value: primaryCrateName, action: {
                            showingCrateSelection = true
                        })
                    }
                    
                    // NFC Tag Management - Only for owners
                    let isTagged = vinyl.isTagged
                    
                    if isInWishlistCrate {
                        // Special call to action for wishlist items
                        Button(action: startWishlistToCollection) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("BOUGHT THIS ALBUM?")
                                        .font(.caption2)
                                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                                    Text("Add to Collection")
                                        .font(.caption)
                                        .fontWeight(.medium)
                                        .foregroundStyle(Color.sonexMilk)
                                }
                                Spacer()
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundColor(Color.sonexAccent)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                        .background(Color.sonexMilk.opacity(0.1))
                    } else if isTagged {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("NFC TAG")
                                    .font(.caption2)
                                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                                Text("Tagged")
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundStyle(Color.sonexMilk)
                            }
                            Spacer()
                            Button("Remove") {
                                showingRemoveTagConfirmation = true
                            }
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundColor(Color.sonexError)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color.sonexMilk.opacity(0.1))
                    } else {
                        Button(action: { Task { await addSpinTag() } }) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("NFC TAG")
                                        .font(.caption2)
                                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                                    Text("Not Tagged")
                                        .font(.caption)
                                        .fontWeight(.medium)
                                        .foregroundStyle(Color.sonexMilk)
                                }
                                Spacer()
                                if isLinkingTag {
                                    ProgressView().tint(Color.sonexAccent)
                                } else {
                                    Text("+ Add Tag")
                                        .font(.caption)
                                        .fontWeight(.medium)
                                        .foregroundColor(Color.sonexAccent)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                        .background(Color.sonexMilk.opacity(0.1))
                    }
                } else {
                    // Non-owner view - show collection status
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("IN YOUR COLLECTION")
                                .font(.caption2)
                                .foregroundStyle(Color.sonexMilk.opacity(0.6))
                            
                            if isCheckingUserCollection {
                                Text("Checking...")
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundStyle(Color.sonexMilk)
                            } else {
                                Text(existsInUserCollection ? "Yes" : "No")
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundStyle(Color.sonexMilk)
                            }
                        }
                        
                        Spacer()
                        
                        if !existsInUserCollection {
                            Button(action: {
                                Task {
                                    await addToWishlist()
                                }
                            }) {
                                HStack(spacing: 4) {
                                    if isAddingToWishlist {
                                        ProgressView()
                                            .progressViewStyle(CircularProgressViewStyle())
                                            .scaleEffect(0.8)
                                    } else {
                                        Image(systemName: "plus")
                                    }
                                    Text("Wishlist")
                                }
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundColor(Color.sonexAccent)
                            }
                            .disabled(isAddingToWishlist)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.sonexMilk.opacity(0.1))
                }
                
                if shouldShowOwnerControls && !isInWishlistCrate {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("LISTING")
                                .font(.caption2)
                                .foregroundStyle(Color.sonexMilk.opacity(0.6))
                            Text(vinyl.forSale ? "Listed" : "Not Listed")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundStyle(Color.sonexMilk)
                        }
                        
                        Spacer()
                        
                        if vinyl.forSale, let askingPrice = vinyl.askingPrice {
                            HStack(spacing: 8) {
                                Text("$\(Int(askingPrice))")
                                    .font(.subheadline)
                                    .fontWeight(.bold)
                                    .foregroundColor(Color.sonexAccent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.sonexAccent.opacity(0.2))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                
                                Button("Edit") {
                                    showingPricingEditor = true
                                }
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundColor(Color.sonexAccent)
                            }
                        } else if vinyl.forSale {
                            Button("Set Price") {
                                showingPricingEditor = true
                            }
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundColor(Color.sonexAccent)
                        } else {
                            Button("List") {
                                showingPricingEditor = true
                            }
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundColor(Color.sonexAccent)
                        }
                        
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.sonexMilk.opacity(0.1))
                    
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .sheet(isPresented: $showingCrateSelection) {
            if shouldShowOwnerControls && !isInWishlistCrate {
                CrateSelectionView(
                    selectedVinyls: [vinyl.id],
                    currentCrateId: vinylCrates.first?.id ?? "",
                    onMove: { newCrateId in
                        Task {
                            await moveVinylToCrateById(newCrateId)
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $showingPricingEditor) {
            if shouldShowOwnerControls && !isInWishlistCrate {
                PricingEditorView(
                    vinyl: vinyl,
                    onSave: { newPrice, forSale in
                        Task {
                            await updateVinylPricing(newPrice: newPrice, forSale: forSale)
                        }
                    },
                    onDelist: {
                        Task {
                            await delistVinyl()
                        }
                    }
                )
            }
        }
    }
    
    @ViewBuilder
    private var deleteSection: some View {
        VStack(spacing: 0) {
            sectionHeader("DANGER ZONE")
            
            Button(action: {
                showingDeleteConfirmation = true
            }) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isInWishlistCrate ? "REMOVE FROM WISHLIST" : "DELETE RECORD")
                            .font(.caption2)
                            .foregroundStyle(Color.sonexMilk.opacity(0.6))
                        Text(isInWishlistCrate ? "Remove this item from your wishlist" : "Permanently remove this record from your collection")
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk)
                            .multilineTextAlignment(.leading)
                    }
                    
                    Spacer()
                    
                    if isDeletingRecord {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexError))
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: isInWishlistCrate ? "heart.slash" : "trash")
                            .font(.caption)
                            .foregroundColor(Color.sonexError)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.sonexError.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .disabled(isDeletingRecord)
        }
        .confirmationDialog(isInWishlistCrate ? "Remove from Wishlist" : "Delete Record", isPresented: $showingDeleteConfirmation) {
            Button(isInWishlistCrate ? "Remove from Wishlist" : "Delete Record", role: .destructive) {
                Task {
                    await deleteRecord()
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            if isInWishlistCrate {
                Text("Are you sure you want to remove \"\(vinyl.title)\" by \(vinyl.artist) from your wishlist?")
            } else {
                Text("Are you sure you want to permanently delete \"\(vinyl.title)\" by \(vinyl.artist) from your collection? This action cannot be undone.")
            }
        }
    }
    
    @ViewBuilder
    private var artifactsSection: some View {
        VStack(spacing: 0) {
            sectionHeader("ARTIFACTS")

            VStack(spacing: 0) {
                if isLoadingArtifacts && artifacts.isEmpty {
                    ProgressView()
                        .tint(Color.sonexAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                } else if artifacts.isEmpty {
                    Text("No artifacts yet. Add a note or photo about this copy: where you found it, an insert, a signature.")
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                } else {
                    ForEach(Array(artifacts.enumerated()), id: \.element.id) { index, artifact in
                        ArtifactRow(
                            artifact: artifact,
                            canDelete: artifact.isDeletable(byOwner: currentUser?.id, viewerOwnsRecord: isCurrentUserOwner),
                            onDelete: { artifactPendingDelete = artifact }
                        )
                        if index < artifacts.count - 1 {
                            Divider().background(Color.sonexMilk.opacity(0.2)).padding(.horizontal, 16)
                        }
                    }
                }

                Divider().background(Color.sonexMilk.opacity(0.2))
                Button { showingAddArtifact = true } label: {
                    Label("Add Artifact", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.sonexAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
            }
            .background(Color.sonexMilk.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .task(id: vinyl.id) { await loadArtifacts() }
        .confirmationDialog("Delete this artifact?",
                            isPresented: Binding(get: { artifactPendingDelete != nil },
                                                 set: { if !$0 { artifactPendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let artifact = artifactPendingDelete { Task { await deleteArtifact(artifact) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It's removed from this record's history.")
        }
    }

    private func loadArtifacts() async {
        guard isCurrentUserOwner else { return }
        isLoadingArtifacts = true
        defer { isLoadingArtifacts = false }
        do {
            artifacts = try await dbManager.fetchArtifacts(vinylId: vinyl.id)
        } catch SonexDBError.noNetworkConnection {
            // Offline is read-only and artifacts aren't cached; leave the list as is.
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func deleteArtifact(_ artifact: Artifact) async {
        do {
            try await dbManager.deleteArtifact(artifact)
            artifacts.removeAll { $0.id == artifact.id }
        } catch {
            actionError = error.localizedDescription
        }
    }
    
    @ViewBuilder
    private func sectionHeader(_ title: String) -> some View {
        HStack {
            Rectangle()
                .fill(Color.sonexMilk.opacity(0.3))
                .frame(height: 1)
            
            Text(title)
                .font(.caption2)
                .fontWeight(.medium)
                .foregroundStyle(Color.sonexMilk.opacity(0.6))
                .padding(.horizontal, 12)
            
            Rectangle()
                .fill(Color.sonexMilk.opacity(0.3))
                .frame(height: 1)
        }
        .padding(.bottom, 8)
    }
    
    @ViewBuilder
    private func detailRow(title: String, value: String, isLast: Bool = false, copyable: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption2)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    Text(value)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(Color.sonexMilk)
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
                Spacer()
                if copyable {
                    let copied = copiedCode == title
                    Button {
                        UIPasteboard.general.string = value
                        copiedCode = title
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            if copiedCode == title { copiedCode = nil }
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.subheadline)
                            .foregroundStyle(Color.sonexAccent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(copied ? "Copied" : "Copy \(title.lowercased())")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, copyable ? 4 : 16)
            .padding(.vertical, copyable ? 2 : 12)
            
            if !isLast {
                Divider()
                    .background(Color.sonexMilk.opacity(0.2))
                    .padding(.horizontal, 16)
            }
        }
    }
    
    @ViewBuilder
    private func settingsRow(title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption2)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                    Text(value)
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(Color.sonexMilk)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(Color.sonexAccent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color.sonexMilk.opacity(0.1))
    }
    
    @ViewBuilder
    private func noteEditorRow(title: String, value: String?, placeholder: String, isLast: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                
                if let value = value, !value.isEmpty {
                    Text(value)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk)
                        .multilineTextAlignment(.leading)
                } else {
                    Text(placeholder)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer()
            Text("Edit")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(Color.sonexAccent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
    
    @ViewBuilder
    private func staticNoteRow(title: String, value: String?, placeholder: String, isLast: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                
                if let value = value, !value.isEmpty {
                    Text(value)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk)
                        .multilineTextAlignment(.leading)
                } else {
                    Text(placeholder)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.5))
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
    
    // MARK: - Helper Methods
    
    private func loadInitialData() async {
        await loadCurrentUser()
        await loadVinylOwner()
        await loadVinylCrates()
        if !isCurrentUserOwner {
            await checkIfVinylExistsInUserCollection()
        }
    }
    
    private func loadCurrentUser() async {
        do {
            let user = try await dbManager.fetchCurrentUser()
            await MainActor.run {
                self.currentUser = user
            }
        } catch {
            print("Failed to load current user: \(error)")
        }
    }
    
    private func loadVinylOwner() async {
        // Only load owner if it's not the current user
        guard let currentUser = currentUser, vinyl.ownerId != currentUser.id else { return }
        
        isLoadingOwner = true
        defer { isLoadingOwner = false }
        
        do {
            let owner = try await dbManager.fetchUserById(vinyl.ownerId)
            await MainActor.run {
                self.vinylOwner = owner
            }
        } catch {
            print("Failed to load vinyl owner: \(error)")
            // Create a placeholder owner on error
            let placeholderOwner = SonexUser(
                id: vinyl.ownerId,
                userId: vinyl.ownerId,
                username: "Unknown User",
                displayName: nil
            )
            await MainActor.run {
                self.vinylOwner = placeholderOwner
            }
        }
    }
    
    private func checkIfVinylExistsInUserCollection() async {
        isCheckingUserCollection = true
        defer { 
            Task { @MainActor in
                isCheckingUserCollection = false
            }
        }
        
        do {
            let exists = try await dbManager.checkVinylExistsInCollection(
                title: vinyl.title,
                artist: vinyl.artist
            )
            await MainActor.run {
                existsInUserCollection = exists
            }
        } catch {
            print("Failed to check user collection: \(error)")
            await MainActor.run {
                existsInUserCollection = false
            }
        }
    }
    
    private func addToWishlist() async {
        isAddingToWishlist = true
        defer {
            Task { @MainActor in
                isAddingToWishlist = false
            }
        }
        
        do {
            guard currentUser != nil else {
                throw SonexDBError.notAuthenticated
            }
            
            // Create a new vinyl entry for the user's wishlist
            let wishlistEntry = try await dbManager.registerVinyl(
                title: vinyl.title,
                artist: vinyl.artist,
                musicBrainzReleaseId: vinyl.musicBrainzReleaseId,
                nfcTagHash: nil, // No NFC tag for wishlist items
                label: vinyl.label,
                year: vinyl.year,
                pressing: vinyl.pressing,
                format: vinyl.format,
                mediaGrade: nil, // No grading for wishlist items
                gradeNotes: nil,
                coverArtUrl: vinyl.coverArtUrl,
                forSale: false,
                askingPrice: nil,
                catalogNumber: vinyl.catalogNumber,
                matrixCode: vinyl.matrixCode,
                barcode: vinyl.barcode,
                releaseEdition: vinyl.releaseEdition,
                editionNotes: nil,
                sleeveGrade: nil,
                locationNote: nil
            )
            
            // Move to wishlist crate
            let wishlistCrateId = try await dbManager.resolveWishlistCrateId()
            let unsortedCrateId = try await dbManager.resolveUnsortedCrateId()
            try await dbManager.moveVinyl(
                entryId: wishlistEntry.id,
                fromCrate: unsortedCrateId,
                toCrate: wishlistCrateId
            )
            
            await MainActor.run {
                existsInUserCollection = true
            }
            
        } catch {
            await MainActor.run { actionError = error.localizedDescription }
        }
    }
    
    // MARK: - Covers (SNX-102)

    /// Saves a cropped front or back cover photo. After the front of a
    /// "photograph both" run, asks for the back.
    private func uploadCover(_ image: UIImage, side: CoverSide) async {
        guard canEditCovers else { return }
        isUploadingImage = true
        defer { isUploadingImage = false }
        do {
            switch side {
            case .front:
                vinyl.coverArtUrl = try await dbManager.replaceFrontCover(image, for: vinyl)
                setShowingBack(false)
                if photographingBoth {
                    photographingBoth = false
                    // Let the cropper close before the next photo dialog opens.
                    try? await Task.sleep(for: .milliseconds(600))
                    captureCover(.back)
                }
            case .back:
                vinyl.backCoverUrl = try await dbManager.setBackCover(image, for: vinyl)
                setShowingBack(true)
            }
        } catch {
            photographingBoth = false
            uploadError = error.localizedDescription
        }
    }

    private func removeBackCover() async {
        guard canEditCovers else { return }
        do {
            try await dbManager.removeBackCover(for: vinyl)
            setShowingBack(false)
            vinyl.backCoverUrl = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    /// SNX-100: a record of the owner's with no cover at all gets a generated sleeve.
    private func generateSleeveIfNeeded() async {
        guard isCurrentUserOwner, (vinyl.coverArtUrl ?? "").isEmpty else { return }
        if let url = await dbManager.generateSleeveIfMissing(for: vinyl) {
            vinyl.coverArtUrl = url
        }
    }
    
    private func loadVinylCrates() async {
        guard shouldShowOwnerControls else { return }
        
        isLoadingCrates = true
        
        do {
            let crates = try await dbManager.fetchCratesForVinyl(vinylId: vinyl.id)
            await MainActor.run {
                self.vinylCrates = crates
            }
        } catch {
            print("Failed to load vinyl crates: \(error)")
            // On error, fallback to showing default or empty state
            await MainActor.run {
                self.vinylCrates = []
            }
        }
        
        isLoadingCrates = false
    }
    
    private func updateLocationNote(_ newLocationNote: String) async {
        guard shouldShowOwnerControls else { return }
        
        isUpdatingLocation = true
        
        do {
            let noteToSave = newLocationNote.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalNote = noteToSave.isEmpty ? nil : noteToSave
            
            try await dbManager.updateVinylLocationNote(
                entryId: vinyl.id,
                locationNote: finalNote
            )
            
            vinyl.locationNote = finalNote
            
            showingLocationEditor = false
        } catch {
            actionError = error.localizedDescription
        }
        
        isUpdatingLocation = false
    }
    
    private func updateGradeNotes(_ newGradeNotes: String) async {
        guard shouldShowOwnerControls else { return }
        
        isUpdatingGradeNotes = true
        
        do {
            try await dbManager.updateVinylField(entryId: vinyl.id, .gradeNotes, to: newGradeNotes)
            let trimmed = newGradeNotes.trimmingCharacters(in: .whitespacesAndNewlines)
            vinyl.gradeNotes = trimmed.isEmpty ? nil : trimmed
            showingGradeNotesEditor = false
        } catch {
            actionError = error.localizedDescription
        }
        
        isUpdatingGradeNotes = false
    }
    
    private func updateEditionNotes(_ newEditionNotes: String) async {
        guard shouldShowOwnerControls else { return }
        
        isUpdatingEditionNotes = true
        
        do {
            try await dbManager.updateVinylField(entryId: vinyl.id, .editionNotes, to: newEditionNotes)
            let trimmed = newEditionNotes.trimmingCharacters(in: .whitespacesAndNewlines)
            vinyl.editionNotes = trimmed.isEmpty ? nil : trimmed
            showingEditionNotesEditor = false
        } catch {
            actionError = error.localizedDescription
        }
        
        isUpdatingEditionNotes = false
    }
    
    // MARK: - Spin Tag (SNX-65)

    /// One hold: read the tag → make sure it isn't linked to another record →
    /// write this record's tag URL → save the link. The tag is written before
    /// the link is saved, so a failed write never leaves the record pointing
    /// at a blank tag.
    private func addSpinTag() async {
        guard shouldShowOwnerControls, !isLinkingTag else { return }
        isLinkingTag = true
        defer { isLinkingTag = false }
        let vinylId = vinyl.id
        do {
            let tagId = try await nfcManager.linkTag { contents in
                try await dbManager.spinTagIdToLink(for: contents, vinylId: vinylId)
            }
            try await dbManager.updateVinylField(entryId: vinyl.id, .nfcTagHash, to: tagId)
            vinyl.nfcTagHash = tagId
        } catch NFCError.scanCancelled {
            return
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func removeSpinTag() async {
        guard shouldShowOwnerControls else { return }
        do {
            try await dbManager.updateVinylField(entryId: vinyl.id, .nfcTagHash, to: nil)
            vinyl.nfcTagHash = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    // MARK: - Wishlist → collection (SNX-64)

    /// Opens the registration flow with this wishlist album filled in.
    private func startWishlistToCollection() {
        // Fill the existing object: replacing it right before presenting left
        // the sheet holding the old, empty one (seen in the simulator, Nov 19).
        let data = collectionRegistration
        data.reset()
        data.isWishlistMove = true
        data.title = vinyl.title
        data.artist = vinyl.artist
        data.label = vinyl.label ?? ""
        data.year = vinyl.year
        data.coverArtUrl = vinyl.coverArtUrl
        data.musicBrainzId = vinyl.musicBrainzReleaseId
        data.barcode = vinyl.barcode ?? ""
        data.catalogNumber = vinyl.catalogNumber ?? ""
        data.isWishlist = false
        showingCollectionRegistration = true
    }

    /// After the flow closes: once the new record is saved, the wishlist entry
    /// is removed (never before, so cancelling keeps the wishlist intact).
    private func finishWishlistToCollection() {
        // If the user switched it back to "Wishlist" in the flow, keep the original.
        guard let saved = collectionRegistration.registeredVinyl, !collectionRegistration.isWishlist else { return }
        Task {
            do {
                try await dbManager.deleteVinyl(entryId: vinyl.id)
                dismiss()
            } catch {
                actionError = "\(saved.title) was added to your collection, but it couldn't be removed from your wishlist: \(error.localizedDescription)"
            }
        }
    }

    private func moveVinylToCrateById(_ newCrateId: String) async {
        guard shouldShowOwnerControls else { return }
        guard !isInWishlistCrate else {
            print("Cannot move vinyl from wishlist crate")
            return
        }
        
        do {
            // Get the current crate ID (first crate that's not "For Sale")
            let currentCrateId = vinylCrates.first?.id ?? ""
            
            if !currentCrateId.isEmpty {
                try await dbManager.moveVinyl(
                    entryId: vinyl.id, 
                    fromCrate: currentCrateId, 
                    toCrate: newCrateId
                )
                await loadVinylCrates() // Refresh the crates
            }
            showingCrateSelection = false
        } catch {
            print("Failed to move vinyl to crate: \(error)")
        }
    }
    
    private func updateVinylPricing(newPrice: Double?, forSale: Bool) async {
        guard shouldShowOwnerControls else { return }
        
        do {
            try await dbManager.updateVinylSaleStatus(
                entryId: vinyl.id,
                forSale: forSale,
                askingPrice: newPrice
            )
            
            vinyl.forSale = forSale
            vinyl.askingPrice = newPrice
            
            await loadVinylCrates() // Refresh crates to update For Sale crate membership
            showingPricingEditor = false
        } catch {
            print("Failed to update vinyl pricing: \(error)")
        }
    }
    
    private func delistVinyl() async {
        guard shouldShowOwnerControls else { return }
        
        do {
            try await dbManager.updateVinylSaleStatus(
                entryId: vinyl.id,
                forSale: false,
                askingPrice: nil
            )
            
            vinyl.forSale = false
            vinyl.askingPrice = nil
            
            await loadVinylCrates() // Refresh crates to remove from For Sale crate
            showingPricingEditor = false
        } catch {
            print("Failed to delist vinyl: \(error)")
        }
    }
    
    private func deleteRecord() async {
        guard shouldShowOwnerControls else { return }
        
        let actionDescription = isInWishlistCrate ? "removal from wishlist" : "deletion"
        print("🗑️ [deleteRecord] Starting \(actionDescription) of vinyl record: \(vinyl.title)")
        
        isDeletingRecord = true
        defer {
            Task { @MainActor in
                isDeletingRecord = false
            }
        }
        
        do {
            // Delete the vinyl record from the database
            // This works the same for both regular records and wishlist items
            try await dbManager.deleteVinyl(entryId: vinyl.id)
            
            print("✅ [deleteRecord] Successfully completed \(actionDescription) of vinyl record")
            
            // Dismiss the view after successful deletion
            await MainActor.run {
                dismiss()
            }
            
        } catch {
            print("❌ [deleteRecord] Failed \(actionDescription) of vinyl record: \(error)")
            
            await MainActor.run {
                deleteError = error.localizedDescription
            }
        }
    }
}

// MARK: - Location Note Editor

struct LocationNoteEditorView: View {
    @Binding var locationNote: String
    let vinylTitle: String
    @Binding var isUpdating: Bool
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTextFieldFocused: Bool
    
    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                
                VStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Location Note")
                            .font(.headline)
                            .foregroundStyle(Color.sonexMilk)
                        
                        Text("Add notes to help you find \"\(vinylTitle)\" in your collection")
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    }
                    
                    TextField("e.g., Bedroom shelf, top row, third from left", text: $locationNote, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .focused($isTextFieldFocused)
                        .lineLimit(3...6)
                    
                    Spacer()
                }
                .padding()
            }
            .navigationTitle("Edit Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundStyle(Color.sonexMilk)
                    .disabled(isUpdating)
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(locationNote)
                    }
                    .foregroundStyle(Color.sonexAccent)
                    .disabled(isUpdating)
                }
            }
            .onAppear {
                isTextFieldFocused = true
            }
        }
    }
}

// MARK: - Grade Notes Editor

struct GradeNotesEditorView: View {
    @Binding var gradeNotes: String
    let vinylTitle: String
    @Binding var isUpdating: Bool
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTextFieldFocused: Bool
    
    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                
                VStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Grade Notes")
                            .font(.headline)
                            .foregroundStyle(Color.sonexMilk)
                        
                        Text("Add notes about the condition and grading of \"\(vinylTitle)\"")
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    }
                    
                    TextField("e.g., Minor scuffs on side A, excellent overall condition", text: $gradeNotes, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .focused($isTextFieldFocused)
                        .lineLimit(3...6)
                    
                    Spacer()
                }
                .padding()
            }
            .navigationTitle("Edit Grade Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundStyle(Color.sonexMilk)
                    .disabled(isUpdating)
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(gradeNotes)
                    }
                    .foregroundStyle(Color.sonexAccent)
                    .disabled(isUpdating)
                }
            }
            .onAppear {
                isTextFieldFocused = true
            }
        }
    }
}

// MARK: - Edition Notes Editor

struct EditionNotesEditorView: View {
    @Binding var editionNotes: String
    let vinylTitle: String
    @Binding var isUpdating: Bool
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTextFieldFocused: Bool
    
    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                
                VStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Edition Notes")
                            .font(.headline)
                            .foregroundStyle(Color.sonexMilk)
                        
                        Text("Add notes about this specific edition or pressing of \"\(vinylTitle)\"")
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    }
                    
                    TextField("e.g., Limited edition colored vinyl, includes bonus tracks", text: $editionNotes, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .focused($isTextFieldFocused)
                        .lineLimit(3...6)
                    
                    Spacer()
                }
                .padding()
            }
            .navigationTitle("Edit Edition Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundStyle(Color.sonexMilk)
                    .disabled(isUpdating)
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(editionNotes)
                    }
                    .foregroundStyle(Color.sonexAccent)
                    .disabled(isUpdating)
                }
            }
            .onAppear {
                isTextFieldFocused = true
            }
        }
    }
}

// MARK: - Placeholder Views (To be implemented)

struct PricingEditorView: View {
    let vinyl: VinylEntry
    let onSave: (Double?, Bool) -> Void
    let onDelist: () -> Void
    
    @State private var priceText: String = ""
    @State private var forSale: Bool = false
    @State private var showingDeleteConfirmation = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isPriceFieldFocused: Bool
    
    private var isValidPrice: Bool {
        guard !priceText.isEmpty else { return false }
        return Double(priceText) != nil && Double(priceText)! > 0
    }
    
    private var currentPrice: Double? {
        Double(priceText)
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                
                VStack(spacing: 24) {
                    // Header section
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Listing Settings")
                            .font(.headline)
                            .foregroundStyle(Color.sonexMilk)
                        
                        Text("Set the asking price for \"\(vinyl.title)\" or remove it from sale")
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    }
                    
                    // List for sale toggle
                    VStack(spacing: 0) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("LIST FOR SALE")
                                    .font(.caption2)
                                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                                Text(forSale ? "Listed" : "Not Listed")
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundStyle(Color.sonexMilk)
                            }
                            
                            Spacer()
                            
                            Toggle("", isOn: $forSale)
                                .tint(Color.sonexAccent)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color.sonexMilk.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    
                    // Price input section
                    if forSale {
                        VStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("ASKING PRICE")
                                    .font(.caption2)
                                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                                
                                HStack(spacing: 8) {
                                    Text("$")
                                        .font(.title2)
                                        .fontWeight(.medium)
                                        .foregroundStyle(Color.sonexMilk)
                                    
                                    TextField("0.00", text: $priceText)
                                        .keyboardType(.decimalPad)
                                        .textFieldStyle(.roundedBorder)
                                        .focused($isPriceFieldFocused)
                                        .font(.title2)
                                        .fontWeight(.medium)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color.sonexMilk.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            
                            if !priceText.isEmpty && !isValidPrice {
                                Text("Please enter a valid price greater than $0")
                                    .font(.caption)
                                    .foregroundStyle(Color.sonexError)
                                    .padding(.horizontal, 16)
                            }
                        }
                    }
                    
                    
                    Spacer()
                }
                .padding()
            }
            .navigationTitle("Edit Pricing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundStyle(Color.sonexMilk)
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let price = forSale ? currentPrice : nil
                        onSave(price, forSale)
                        dismiss()
                    }
                    .foregroundStyle(Color.sonexAccent)
                    .disabled(forSale && !isValidPrice)
                }
            }
            .onAppear {
                // Initialize with current values
                forSale = vinyl.forSale
                if let askingPrice = vinyl.askingPrice {
                    priceText = String(format: "%.0f", askingPrice)
                }
                
                // Focus price field if listing for sale
                if forSale {
                    isPriceFieldFocused = true
                }
            }
            .confirmationDialog("Remove from Sale", isPresented: $showingDeleteConfirmation) {
                Button("Remove from Sale", role: .destructive) {
                    onDelist()
                    dismiss()
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Are you sure you want to remove \"\(vinyl.title)\" from sale?")
            }
        }
    }
}
