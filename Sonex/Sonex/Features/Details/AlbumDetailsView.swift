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
                        albumInfoSection
                        detailsSection
                        
                        // Hide notes and artifacts sections for wishlist items
                        if !isInWishlistCrate {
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
        .photoCaptureFlow(
            isPresented: $showCameraView,
            options: PhotoCaptureOptions(title: "Album Cover", cameraHint: "Take a photo of the album cover", crop: .square)
        ) { image in
            Task { await uploadCoverArt(image) }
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
        .onChange(of: isUploadingImage) { oldValue, newValue in
            print("🔄 [UI] isUploadingImage changed from \(oldValue) to \(newValue)")
        }
        .onChange(of: vinyl.coverArtUrl) { oldValue, newValue in
            print("🔄 [UI] coverArtUrl changed from '\(oldValue ?? "nil")' to '\(newValue ?? "nil")'")
            // Force AsyncImage refresh when cover art URL changes
            imageRefreshId = UUID()
        }
        .task {
            await loadInitialData()
            if !isCurrentUserOwner {
                viewerWishlistKeys = await dbManager.wishlistAlbumKeys()
            }
        }
    }
    
    @ViewBuilder
    private var albumArtworkSection: some View {
        VStack(spacing: 16) {
            ZStack(alignment: .topTrailing) {
                // Disk-cached so the cover shows offline (SNX-30).
                CachedAsyncImageView(url: vinyl.coverArtUrl) {
                    RoundedRectangle(cornerRadius: CoverStyle.cornerRadius)
                        .fill(Color.sonexSurfaceElevated.opacity(0.3))
                        .overlay {
                            if isUploadingImage {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexMilk))
                                    .scaleEffect(1.2)
                            } else {
                                Image(systemName: "music.note")
                                    .font(.system(size: 40))
                                    .foregroundStyle(Color.sonexMilk.opacity(0.5))
                            }
                        }
                }
                .scaledToFill()
                .frame(width: 350, height: 350)
                .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                .id(imageRefreshId) // Force refresh when ID changes
                .coverStickers(CoverStickers(vinyl: vinyl, isWishlisted: showsWishlistSticker, size: 48), inset: 12)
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
                
                // Camera Button - Only visible to owner and not for wishlist items
                if shouldShowOwnerControls && !isInWishlistCrate {
                    Button(action: {
                        showCameraView = true
                    }) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(Color.sonexMilk)
                            .frame(width: 32, height: 32)
                            .background(
                                Circle()
                                    .fill(Color.sonexEspresso.opacity(0.7))
                                    .overlay(
                                        Circle()
                                            .stroke(Color.sonexMilk.opacity(0.3), lineWidth: 1)
                                    )
                            )
                    }
                    .padding(.top, 8)
                    .padding(.trailing, 8)
                    .disabled(isUploadingImage)
                }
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
                    }
                }
                
                Text(vinyl.artist)
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexAccent)
                    .multilineTextAlignment(.center)
                
                if let format = vinyl.format {
                    Text(format)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                        .multilineTextAlignment(.center)
                }
            }
        }
    }
    
    @ViewBuilder
    private var detailsSection: some View {
        VStack(spacing: 0) {
            sectionHeader("DETAILS")
            
            VStack(spacing: 0) {
                // Owner information - show if current user is not the owner
                if !isCurrentUserOwner {
                    let ownerName = vinylOwner?.displayName ?? vinylOwner?.username ?? "Unknown Owner"
                    
                    NavigationLink(destination: UserDetailsView(userId: vinyl.ownerId)) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("OWNER")
                                    .font(.caption2)
                                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                                Text(ownerName)
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundStyle(Color.sonexMilk)
                            }
                            
                            Spacer()
                            
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(Color.sonexMilk.opacity(0.4))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                
                // NFC Tag status
                let isTagged = vinyl.isTagged
                detailRow(title: "NFC TAG", value: isTagged ? "Tagged" : "Not Tagged")
                
                detailRow(title: "PRESSING", value: vinyl.releaseEdition.rawValue.capitalized)
                
                // Hide barcode for wishlist items
                if !isInWishlistCrate, let barcode = vinyl.barcode, !barcode.isEmpty {
                    let hasMatrixCatalog = vinyl.matrixCode?.isEmpty == false && vinyl.catalogNumber?.isEmpty == false
                    detailRow(title: "BARCODE", value: barcode, isLast: !hasMatrixCatalog)
                }
                
                if let matrixCode = vinyl.matrixCode, !matrixCode.isEmpty,
                   let catalogNumber = vinyl.catalogNumber, !catalogNumber.isEmpty {
                    detailRow(title: "MATRIX / CATALOG", value: "\(matrixCode) - \(catalogNumber)", isLast: true)
                }
                
                // This ensures we always have at least one view in the VStack
                if vinyl.pressing?.isEmpty != false && vinyl.createdAt == nil && 
                   (vinyl.matrixCode?.isEmpty != false || vinyl.catalogNumber?.isEmpty != false) &&
                   vinyl.barcode?.isEmpty != false {
                    HStack {
                        Text("No additional details available")
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk.opacity(0.5))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        Spacer()
                    }
                }
            }
            .background(Color.sonexMilk.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
    
    @ViewBuilder
    private var albumInfoSection: some View {
        VStack(alignment: .center, spacing: 8) {
            // Combine label and year in a single line
            HStack(spacing: 8) {
                if let label = vinyl.label, !label.isEmpty {
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                        .multilineTextAlignment(.center)
                }
                
                if let label = vinyl.label, !label.isEmpty, let year = vinyl.year {
                    Text("•")
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.4))
                }
                
                if let year = vinyl.year {
                    Text(String(year))
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                }
            }
            
            // Format display is now hidden - removed the format section entirely
        }
    }
    
    @ViewBuilder
    private var notesSection: some View {
        VStack(spacing: 0) {
            sectionHeader("NOTES")
            
            VStack(spacing: 0) {
                // Location Notes
                if shouldShowOwnerControls {
                    Button(action: {
                        editedLocationNote = vinyl.locationNote ?? ""
                        showingLocationEditor = true
                    }) {
                        noteEditorRow(
                            title: "LOCATION",
                            value: vinyl.locationNote,
                            placeholder: "Location notes will help you find this record in your collection"
                        )
                    }
                } else {
                    staticNoteRow(
                        title: "LOCATION",
                        value: vinyl.locationNote,
                        placeholder: "No location notes"
                    )
                }
                
                Divider()
                    .background(Color.sonexMilk.opacity(0.2))
                    .padding(.horizontal, 16)
                
                // Grade Notes
                if shouldShowOwnerControls {
                    Button(action: {
                        editedGradeNotes = vinyl.gradeNotes ?? ""
                        showingGradeNotesEditor = true
                    }) {
                        noteEditorRow(
                            title: "GRADING",
                            value: vinyl.gradeNotes,
                            placeholder: "Add notes about the condition and grading of this record"
                        )
                    }
                } else {
                    staticNoteRow(
                        title: "GRADING",
                        value: vinyl.gradeNotes,
                        placeholder: "No grading notes"
                    )
                }
                
                Divider()
                    .background(Color.sonexMilk.opacity(0.2))
                    .padding(.horizontal, 16)
                
                // Edition Notes
                if shouldShowOwnerControls {
                    Button(action: {
                        editedEditionNotes = vinyl.editionNotes ?? ""
                        showingEditionNotesEditor = true
                    }) {
                        noteEditorRow(
                            title: "EDITION",
                            value: vinyl.editionNotes,
                            placeholder: "Add notes about this specific edition or pressing",
                            isLast: true
                        )
                    }
                } else {
                    staticNoteRow(
                        title: "EDITION",
                        value: vinyl.editionNotes,
                        placeholder: "No edition notes",
                        isLast: true
                    )
                }
            }
            .background(Color.sonexMilk.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .sheet(isPresented: $showingLocationEditor) {
            if shouldShowOwnerControls {
                LocationNoteEditorView(
                    locationNote: $editedLocationNote,
                    vinylTitle: vinyl.title,
                    isUpdating: $isUpdatingLocation,
                    onSave: { newLocationNote in
                        Task {
                            await updateLocationNote(newLocationNote)
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $showingGradeNotesEditor) {
            if shouldShowOwnerControls {
                GradeNotesEditorView(
                    gradeNotes: $editedGradeNotes,
                    vinylTitle: vinyl.title,
                    isUpdating: $isUpdatingGradeNotes,
                    onSave: { newGradeNotes in
                        Task {
                            await updateGradeNotes(newGradeNotes)
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $showingEditionNotesEditor) {
            if shouldShowOwnerControls {
                EditionNotesEditorView(
                    editionNotes: $editedEditionNotes,
                    vinylTitle: vinyl.title,
                    isUpdating: $isUpdatingEditionNotes,
                    onSave: { newEditionNotes in
                        Task {
                            await updateEditionNotes(newEditionNotes)
                        }
                    }
                )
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
    private func detailRow(title: String, value: String, isLast: Bool = false) -> some View {
        VStack(spacing: 0) {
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
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            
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
            guard let currentUserId = currentUser?.id else {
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
    
    @MainActor
    private func uploadCoverArt(_ image: UIImage) async {
        guard shouldShowOwnerControls else {
            print("❌ [uploadCoverArt] Non-owner attempted to upload cover art")
            return
        }
        
        print("🚀 [uploadCoverArt] Starting upload process...")
        print("🔄 [uploadCoverArt] Setting isUploadingImage to true")
        isUploadingImage = true
        uploadError = nil
        
        defer {
            print("🔄 [uploadCoverArt] Setting isUploadingImage to false (defer)")
            isUploadingImage = false
        }
        
        do {
            // Remember the old upload; it's removed only after the new cover is
            // saved, so a failed upload never leaves the record pointing at a
            // deleted file (BUG-34).
            let previousUrl = vinyl.coverArtUrl

            print("☁️ [uploadCoverArt] Starting upload to storage...")
            
            // Create a temporary VinylRegistrationData for the upload function
            var tempRegistrationData = VinylRegistrationData()
//            tempRegistrationData.id = vinyl.id
            tempRegistrationData.title = vinyl.title
            tempRegistrationData.artist = vinyl.artist
            
            let coverArtUrl = try await SonexDBManager.shared.uploadAndSetCoverArt(
                for: tempRegistrationData,
                image: image
            )
            
            print("✅ Successfully uploaded cover art: \(coverArtUrl)")
            print("🔄 [uploadCoverArt] Updating vinyl.coverArtUrl to: \(coverArtUrl)")
            
            // Update the vinyl entry in the database
            try await SonexDBManager.shared.updateVinylCoverArt(
                entryId: vinyl.id,
                coverArtUrl: coverArtUrl
            )

            if let previousUrl, !previousUrl.isEmpty, previousUrl != coverArtUrl,
               isSupabaseStorageUrl(previousUrl) {
                do {
                    try await SonexDBManager.shared.deleteCoverArtFromStorage(url: previousUrl)
                } catch {
                    // Leaves an orphaned file at worst; the record is already correct.
                    print("⚠️ [uploadCoverArt] Couldn't remove the previous cover: \(error)")
                }
            }
            
            // Force UI update by explicitly setting the cover art URL and refreshing AsyncImage
            await MainActor.run {
                print("🎯 [uploadCoverArt] MainActor: Updating vinyl coverArtUrl")
                // Create updated vinyl entry
                vinyl = VinylEntry(
                    id: vinyl.id,
                    ownerId: vinyl.ownerId,
                    musicBrainzReleaseId: vinyl.musicBrainzReleaseId,
                    nfcTagHash: vinyl.nfcTagHash,
                    title: vinyl.title,
                    artist: vinyl.artist,
                    label: vinyl.label,
                    year: vinyl.year,
                    pressing: vinyl.pressing,
                    format: vinyl.format,
                    mediaGrade: vinyl.mediaGrade,
                    gradeNotes: vinyl.gradeNotes,
                    coverArtUrl: coverArtUrl,
                    forSale: vinyl.forSale,
                    askingPrice: vinyl.askingPrice,
                    createdAt: vinyl.createdAt,
                    catalogNumber: vinyl.catalogNumber,
                    matrixCode: vinyl.matrixCode,
                    barcode: vinyl.barcode,
                    releaseEdition: vinyl.releaseEdition,
                    editionNotes: vinyl.editionNotes,
                    sleeveGrade: vinyl.sleeveGrade,
                    locationNote: vinyl.locationNote
                )
                imageRefreshId = UUID() // Force AsyncImage to refresh
                print("🔄 [uploadCoverArt] MainActor: Generated new imageRefreshId: \(imageRefreshId)")
            }
            
        } catch {
            print("❌ Failed to upload cover art: \(error)")
            await MainActor.run {
                print("❌ [uploadCoverArt] MainActor: Setting upload error")
                uploadError = error.localizedDescription
            }
        }
        
        print("🏁 [uploadCoverArt] Upload process completed")
    }
    
    private func isSupabaseStorageUrl(_ urlString: String) -> Bool {
        // Check if the URL is from Supabase storage
        // Typical Supabase storage URLs contain patterns like:
        // - supabase.co/storage/v1/object/public/
        // - supabase.in/storage/v1/object/public/
        return urlString.contains("supabase") && urlString.contains("/storage/v1/object/")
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
            
            // Update the local vinyl object to reflect the change
            vinyl = VinylEntry(
                id: vinyl.id,
                ownerId: vinyl.ownerId,
                musicBrainzReleaseId: vinyl.musicBrainzReleaseId,
                nfcTagHash: vinyl.nfcTagHash,
                title: vinyl.title,
                artist: vinyl.artist,
                label: vinyl.label,
                year: vinyl.year,
                pressing: vinyl.pressing,
                format: vinyl.format,
                mediaGrade: vinyl.mediaGrade,
                gradeNotes: vinyl.gradeNotes,
                coverArtUrl: vinyl.coverArtUrl,
                forSale: vinyl.forSale,
                askingPrice: vinyl.askingPrice,
                createdAt: vinyl.createdAt,
                catalogNumber: vinyl.catalogNumber,
                matrixCode: vinyl.matrixCode,
                barcode: vinyl.barcode,
                releaseEdition: vinyl.releaseEdition,
                editionNotes: vinyl.editionNotes,
                sleeveGrade: vinyl.sleeveGrade,
                locationNote: finalNote
            )
            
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
            
            // Update local vinyl object
            vinyl = VinylEntry(
                id: vinyl.id,
                ownerId: vinyl.ownerId,
                musicBrainzReleaseId: vinyl.musicBrainzReleaseId,
                nfcTagHash: vinyl.nfcTagHash,
                title: vinyl.title,
                artist: vinyl.artist,
                label: vinyl.label,
                year: vinyl.year,
                pressing: vinyl.pressing,
                format: vinyl.format,
                mediaGrade: vinyl.mediaGrade,
                gradeNotes: vinyl.gradeNotes,
                coverArtUrl: vinyl.coverArtUrl,
                forSale: forSale,
                askingPrice: newPrice,
                createdAt: vinyl.createdAt,
                catalogNumber: vinyl.catalogNumber,
                matrixCode: vinyl.matrixCode,
                barcode: vinyl.barcode,
                releaseEdition: vinyl.releaseEdition,
                editionNotes: vinyl.editionNotes,
                sleeveGrade: vinyl.sleeveGrade,
                locationNote: vinyl.locationNote
            )
            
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
            
            // Update local vinyl object
            vinyl = VinylEntry(
                id: vinyl.id,
                ownerId: vinyl.ownerId,
                musicBrainzReleaseId: vinyl.musicBrainzReleaseId,
                nfcTagHash: vinyl.nfcTagHash,
                title: vinyl.title,
                artist: vinyl.artist,
                label: vinyl.label,
                year: vinyl.year,
                pressing: vinyl.pressing,
                format: vinyl.format,
                mediaGrade: vinyl.mediaGrade,
                gradeNotes: vinyl.gradeNotes,
                coverArtUrl: vinyl.coverArtUrl,
                forSale: false,
                askingPrice: nil,
                createdAt: vinyl.createdAt,
                catalogNumber: vinyl.catalogNumber,
                matrixCode: vinyl.matrixCode,
                barcode: vinyl.barcode,
                releaseEdition: vinyl.releaseEdition,
                editionNotes: vinyl.editionNotes,
                sleeveGrade: vinyl.sleeveGrade,
                locationNote: vinyl.locationNote
            )
            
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
