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
    @Environment(TabRouter.self) private var router

    var body: some View {
        ZStack {
            TabLavaBackdrop(tab: .scan)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    TurntableView(isSpinning: router.selectedTab == .scan)
                        .frame(maxWidth: 360)
                        .frame(maxWidth: .infinity)
                    if !recent.isEmpty { recentlyAdded }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) { actions }
        }
        .onChange(of: nfcManager.scannedTagHash) { _, tagHash in
            if let tagHash { handleScannedTag(tagHash) }
        }
        .sheet(isPresented: $showingRegistrationFlow) { registrationFlowSheet }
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tap")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(Color.sonexMilk)
                .accessibilityAddTraits(.isHeader)
            Text("Build your collection, one record at a time.")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
        }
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
            HStack(spacing: 10) {
                ForEach(recent.prefix(4)) { record in
                    Button { detailsRecord = record } label: {
                        CachedAsyncImageView(url: record.coverArtUrl) {
                            RoundedRectangle(cornerRadius: CoverStyle.cornerRadius).fill(Color.sonexSurfaceElevated)
                        }
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(record.title) by \(record.artist)")
                }
                ForEach(0..<max(0, 4 - recent.prefix(4).count), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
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
            Button {
                registrationData.reset()
                errorMessage = nil
                if nfcManager.isScanning { nfcManager.stopScanning() } else { nfcManager.startScanning() }
            } label: {
                Label(isCheckingTag ? "Checking Tag…" : (nfcManager.isScanning ? "Cancel Scan" : "Scan a Spin Tag"),
                      systemImage: "wave.3.right")
                    .font(.headline)
                    .foregroundStyle(Color.sonexMilk)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.sonexMilk.opacity(0.8), lineWidth: 1.5))
            }
            .disabled(isCheckingTag || !nfcManager.isAvailable)
            Text(nfcManager.isAvailable ? "Got a Spin Tag? Tap it to link it to a record."
                                        : "Spin Tags need an iPhone with NFC.")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.6))
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 96) // clears the dock
    }

    // MARK: Data

    private func loadRecent() async {
        recent = (try? await dbManager.fetchRecentlyAddedRecords(limit: 4)) ?? recent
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
