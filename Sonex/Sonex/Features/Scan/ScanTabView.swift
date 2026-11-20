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

struct ScanTabView: View {
    @State private var registrationData = VinylRegistrationData()
    @State private var nfcManager = NFCManager()
    @State private var dbManager = SonexDBManager.shared
    @State private var showingRegistrationFlow = false
    @State private var isCheckingTag = false
    @State private var errorMessage: String?
    
    var body: some View {
        ZStack {
            SonexBackdrop()
            
            VStack(spacing: 24) {
                Spacer()
                headerSection
                
                Spacer()
                
                nfcScanningSection
                
                Spacer()
            }
            .padding()
        }
        .onChange(of: nfcManager.scannedTagHash) { tagHash in
            if let tagHash = tagHash {
                handleScannedTag(tagHash)
            }
        }
        .sheet(isPresented: $showingRegistrationFlow) {
            registrationFlowSheet
        }
    }
    
    @ViewBuilder
    private var headerSection: some View {
        VStack(spacing: 8) {
            Text("Add a Record")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundStyle(Color.sonexMilk)
            
            Text("Scan a blank Spin Tag to add a record.")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }
    
    @ViewBuilder
    private var nfcScanningSection: some View {
        VStack(spacing: 32) {
            nfcAnimationView
            
            VStack(spacing: 8) {
                scanButton
                newVinylButton
            }
            
            statusMessagesView
        }
    }
    
    @ViewBuilder
    private var nfcAnimationView: some View {
        ZStack {
            // Outer rings - animated
            ForEach(0..<3, id: \.self) { index in
                animatedRing(for: index)
            }
            
            nfcCenterCircle
        }
    }
    
    @ViewBuilder
    private func animatedRing(for index: Int) -> some View {
        let ringSize = 200 + CGFloat(index * 40)
        let animationDelay = Double(index) * 0.3
        let baseAnimation = Animation.easeInOut(duration: 2.0)
            .repeatForever(autoreverses: true)
            .delay(animationDelay)
        
        Circle()
            .strokeBorder(Color.sonexAccent.opacity(0.3), lineWidth: 2)
            .frame(width: ringSize, height: ringSize)
            .scaleEffect(nfcManager.isScanning ? 1.2 : 1.0)
            .opacity(nfcManager.isScanning ? 0.2 : 0.6)
            .animation(baseAnimation, value: nfcManager.isScanning)
    }
    
    @ViewBuilder
    private var nfcCenterCircle: some View {
        ZStack {
            Circle()
                .fill(Color.sonexAccent.opacity(0.1))
                .frame(width: 160, height: 160)
            
            Circle()
                .strokeBorder(Color.sonexAccent, lineWidth: 3)
                .frame(width: 160, height: 160)
            
            VStack(spacing: 8) {
                Image(systemName: "wave.3.right.circle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.sonexAccent)
                
                nfcStatusText
            }
        }
    }
    
    @ViewBuilder
    private var nfcStatusText: some View {
        if isCheckingTag {
            Text("Checking Tag...")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
        } else if nfcManager.isScanning {
            Text("Scanning...")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
        }
    }
    @ViewBuilder 
    private var newVinylButton: some View {
        Button(action: {
            // Start registration flow without NFC tag
            registrationData.reset()
            registrationData.nfcTagHash = nil
            showingRegistrationFlow = true
        }) {
            Text("or add vinyl without a tag")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
                .underline()
        }
    }
    @ViewBuilder
    private var scanButton: some View {
        Button(action: {
            registrationData.reset()
            if nfcManager.isScanning {
                nfcManager.stopScanning()
            } else {
                nfcManager.startScanning()
            }
        }) {
            scanButtonContent
        }
        .disabled(isCheckingTag || !nfcManager.isAvailable)
        .padding(.horizontal, 32)
    }
    
    @ViewBuilder
    private var scanButtonContent: some View {
        HStack(spacing: 12) {
            Image(systemName: nfcManager.isScanning ? "stop.fill" : "wave.3.right.circle.fill")
                .font(.title3)
            
            Text(nfcManager.isScanning ? "Cancel Scan" : "Start Scanning")
                .fontWeight(.semibold)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 50)
        .foregroundStyle(nfcManager.isScanning ? Color.sonexMilk : Color.sonexBackground)
        .background(nfcManager.isScanning ? Color.sonexError : Color.sonexAccent)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
    
    @ViewBuilder
    private var statusMessagesView: some View {
        VStack(spacing: 8) {
            if let error = errorMessage ?? nfcManager.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.sonexError)
                    .multilineTextAlignment(.center)
            }
            
            if !nfcManager.isAvailable {
                Text("Spin Tags need an iPhone with NFC")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 32)
    }
    
    @ViewBuilder
    private var registrationFlowSheet: some View {
        VinylRegistrationFlowView(
            registrationData: registrationData,
            onComplete: { vinyl in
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
        
        Task {
            do {
                // Check if tag is already registered
                let existingVinyl = try await dbManager.checkNFCTagRegistration(tagHash: tagHash)
                
                await MainActor.run {
                    if let vinyl = existingVinyl {
                        // Tag is already registered - show error message
                        errorMessage = "This tag is already registered to \"\(vinyl.title)\" by \(vinyl.artist). Registered tags can only be read through background NFC detection."
                        nfcManager.stopScanning()
                    } else {
                        // Start registration flow for blank tag
                        registrationData.nfcTagHash = tagHash
                        showingRegistrationFlow = true
                        nfcManager.stopScanning()
                    }
                    isCheckingTag = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = "Failed to check tag registration: \(error.localizedDescription)"
                    isCheckingTag = false
                }
            }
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
