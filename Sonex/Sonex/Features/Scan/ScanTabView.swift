//
//  ScanTabView.swift
//  Sonex
//
//  Created by Ricardo Payares on 3/31/26.
//

//
//  ScanTabView.swift
//  Sonex
//
//  Created by Ricardo Payares on 3/31/26.
//

import SwiftUI
import SonexShared

/// The Tap tab (VIS-17, design T5): vinyl-first. A turntable, the records
/// you added last, and two buttons: add a record (no tag needed) or scan a
/// Spin Tag (SNX-65 flow).
struct ScanTabView: View {
    @State private var registrationData = VinylRegistrationData()
    @State private var nfcManager = NFCManager()
    @State private var dbManager = SonexDBManager.shared
    @State private var showingRegistrationFlow = false
    @State private var isCheckingTag = false
    @State private var errorMessage: String?
    @State private var recent: [VinylEntry] = []
    @State private var detailsRecord: VinylEntry?
    @State private var showingAllRecent = false
    @State private var showingBarcodeScanner = false
    /// Read by the scanner; the album search opens once the scanner has closed.
    @State private var scannedBarcode: String?
    /// VIS-28: two rows of three.
    private static let recentCount = 6
    @Environment(TabRouter.self) private var router

    var body: some View {
        ZStack {
            TabBackdrop(tab: .scan)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    TurntableView(isSpinning: router.selectedTab == .scan)
                        .frame(maxWidth: 360)
                        .frame(maxWidth: .infinity)
                    if !recent.isEmpty { recentlyAdded }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) { actions }
        }
        .onChange(of: nfcManager.scannedTagHash) { _, tagHash in
            if let tagHash { handleScannedTag(tagHash) }
        }
        .sheet(isPresented: $showingRegistrationFlow) { registrationFlowSheet }
        .sheet(isPresented: $showingBarcodeScanner, onDismiss: startBarcodeRegistration) {
            BarcodeScannerSheet { barcode in
                scannedBarcode = barcode
                showingBarcodeScanner = false
            }
        }
        .sheet(item: $detailsRecord) { AlbumDetailsView(vinyl: $0) }
        .sheet(isPresented: $showingAllRecent) { RecentlyAddedListView() }
        .task { await loadRecent() }
        .onReceive(NotificationCenter.default.publisher(for: .collectionDidChange)) { _ in
            Task { await loadRecent() }
        }
        // A record I sold through an exchange leaves my collection.
        .onReceive(NotificationCenter.default.publisher(for: .liveUserChange)) { note in
            guard let change = note.object as? LiveChange, change.table == .exchanges else { return }
            Task { await loadRecent() }
        }
    }

    // MARK: Header

    /// The "Tap" title is the navigation bar's large title (34 pt bold).
    private var header: some View {
        Text("Build your collection, one record at a time.")
            .font(.subheadline)
            .foregroundStyle(Color.sonexMilk.opacity(0.9))
    }

    // MARK: Recently added (VIS-17c)

    private var recentlyAdded: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recently added")
                    .font(.headline)
                    .foregroundStyle(Color.sonexMilk)
                Spacer()
                Button("See all") { showingAllRecent = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sonexAccent)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(recent.prefix(Self.recentCount)) { record in
                    Button { detailsRecord = record } label: {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                CachedAsyncImageView(url: record.coverArtUrl) {
                                    Rectangle().fill(Color.sonexSurfaceElevated)
                                }
                                .scaledToFill()
                            }
                            .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                            .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(record.title) by \(record.artist)")
                }
            }
        }
    }

    // MARK: Buttons (VIS-17d)

    private var actions: some View {
        VStack(spacing: 10) {
            if let error = errorMessage ?? nfcManager.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.sonexError)
                    .multilineTextAlignment(.center)
            }
            Button {
                registrationData.reset()
                registrationData.nfcTagHash = nil
                showingRegistrationFlow = true
            } label: {
                Label("Add a Vinyl to Your Collection", systemImage: "plus")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.sonexEspresso)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .padding(.horizontal, 8)
                    .background(Color.sonexNeon, in: RoundedRectangle(cornerRadius: 14))
            }
            HStack(spacing: 10) {
                // SNX-92: finds the album by the barcode on its sleeve.
                Button {
                    errorMessage = nil
                    scannedBarcode = nil
                    showingBarcodeScanner = true
                } label: {
                    secondaryLabel("Scan Barcode", icon: "barcode.viewfinder")
                }
                Button {
                    registrationData.reset()
                    errorMessage = nil
                    if nfcManager.isScanning { nfcManager.stopScanning() } else { nfcManager.startScanning() }
                } label: {
                    secondaryLabel(isCheckingTag ? "Checking…" : (nfcManager.isScanning ? "Cancel Scan" : "Scan Spin Tag"),
                                   icon: "wave.3.right")
                }
                .disabled(isCheckingTag || !nfcManager.isAvailable)
                .opacity(nfcManager.isAvailable ? 1 : 0.5)
            }
            Text(nfcManager.isAvailable ? "Got a Spin Tag? Tap it to link it to a record."
                                        : "Spin Tags need an iPhone with NFC.")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.85))
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 90) // clears the dock (same clearance as the other tabs)
    }

    private func secondaryLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(Color.sonexMilk)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 6)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.sonexMilk.opacity(0.8), lineWidth: 1.5))
    }

    // MARK: Data

    private func loadRecent() async {
        recent = (try? await dbManager.fetchRecentlyAddedRecords(limit: Self.recentCount)) ?? recent
    }

    /// The scanner closed with a barcode: search for that album (SNX-92).
    private func startBarcodeRegistration() {
        guard let barcode = scannedBarcode else { return }
        scannedBarcode = nil
        registrationData.reset()
        registrationData.barcode = barcode
        showingRegistrationFlow = true
    }

    @ViewBuilder
    private var registrationFlowSheet: some View {
        VinylRegistrationFlowView(
            registrationData: registrationData,
            onComplete: { _ in
                showingRegistrationFlow = false
                registrationData.reset()
            },
            onCancel: {
                showingRegistrationFlow = false
                registrationData.reset()
            }
        )
    }

    private func handleScannedTag(_ tagHash: String) {
        isCheckingTag = true
        errorMessage = nil
        let contents = nfcManager.scannedTag ?? .blank

        Task {
            do {
                // A tag linked to a record is refused here; a blank tag gets a
                // new id from the server (SNX-85).
                if let id = contents.id, let vinyl = try await dbManager.checkNFCTagRegistration(tagHash: id) {
                    errorMessage = "This tag is already registered to \"\(vinyl.title)\" by \(vinyl.artist). Tap it with the app closed to open the record."
                } else {
                    let tagId = try await dbManager.spinTagIdToLink(for: contents, vinylId: nil)
                    registrationData.nfcTagHash = tagId
                    registrationData.tagAlreadyEncoded = contents.isCurrentFormat && contents.id == tagId
                    showingRegistrationFlow = true
                }
            } catch {
                errorMessage = "Couldn't check the tag: \(error.localizedDescription)"
            }
            nfcManager.stopScanning()
            isCheckingTag = false
        }
    }
}

struct VinylRegistrationFlowView: View {
    @Bindable var registrationData: VinylRegistrationData
    let onComplete: (VinylEntry) -> Void
    let onCancel: () -> Void
    
    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                
                switch registrationData.currentStep {
                case .nfcScan:
                    EmptyView()
                case .recordSearch:
                    RecordSearchView(registrationData: registrationData)
                case .coverSelect:
                    CoverSelectionView(registrationData: registrationData)
                case .albumCodes:
                    AlbumCodesView(registrationData: registrationData)
                case .albumDescription:
                    AlbumDescriptionView(registrationData: registrationData)
                case .grading:
                    GradingView(registrationData: registrationData)
                case .pricing:
                    PricingView(registrationData: registrationData)
                case .confirmation:
                    ConfirmationView(
                        registrationData: registrationData,
                        onComplete: { vinyl in
                            onComplete(vinyl)
                        }
                    )
                }
            }
            .onChange(of: registrationData.currentStep) { oldValue, newValue in
                print("🔄 Step changed from \(oldValue) to \(newValue)")
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onCancel()
                    }
                }
                
                ToolbarItem(placement: .principal) {
                    Text(registrationData.currentStep.title)
                        .foregroundStyle(Color.sonexMilk)
                        .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            registrationData.currentStep = .recordSearch
        }
    }
}

extension VinylRegistrationData.RegistrationStep {
    var title: String {
        switch self {
        case .nfcScan:          return "Link Tag"
        case .recordSearch:     return "Find Record"
        case .coverSelect:      return "Select Cover"
        case .albumCodes:       return "Album Codes"
        case .albumDescription: return "Description"
        case .grading:          return "Grading"
        case .pricing:          return "Est. Value"
        case .confirmation:     return "Confirmation"
        }
    }
}
