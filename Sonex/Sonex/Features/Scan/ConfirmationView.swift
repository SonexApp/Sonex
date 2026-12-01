//
//  ConfirmationView.swift
//  Sonex
//
//  Created by Assistant on 4/14/26.
//

import SwiftUI
import SonexShared

struct ConfirmationView: View {
    @Bindable var registrationData: VinylRegistrationData
    private let dbManager = SonexDBManager.shared
    @State private var nfcManager = NFCManager()
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var isConfirming = false
    @State private var hasTagHash = false
    @State private var crateName: String = "Unsorted"
    @Environment(\.dismiss) private var dismiss
    
    let onComplete: (VinylEntry) -> Void
    
    var body: some View {
        ZStack {
            SonexBackdrop()
            
            if isLoading {
                loadingView
            } else if let vinyl = registrationData.registeredVinyl {
                confirmationContent(for: vinyl)
            } else {
                // No album associated with this tag hash
                noAlbumView
            }
        }
        .task {
            await loadRegisteredVinyl()
        }
    }
    
    @ViewBuilder
    private var loadingView: some View {
        VStack(spacing: 24) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: .sonexAccent))
                .scaleEffect(1.5)
            
            Text("Fetching your registered vinyl...")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
        }
    }
    
    @ViewBuilder
    private func confirmationContent(for vinyl: VinylEntry) -> some View {
        ScrollView {
            VStack(spacing: 24) {
                if registrationData.isWishlist {
                    Label("Added to your Wishlist", systemImage: "heart.fill")
                        .font(.headline)
                        .foregroundStyle(Color.sonexAccent)
                }
                albumArtworkSection(for: vinyl)
                albumInfoSection(for: vinyl)
                detailsSection(for: vinyl)
                settingsSection(for: vinyl)
                confirmButton
            }
            .padding()
        }
    }
    
    @ViewBuilder
    private func albumArtworkSection(for vinyl: VinylEntry) -> some View {
        VStack(spacing: 16) {
            AsyncImage(url: URL(string: vinyl.coverArtUrl ?? "")) { image in
                image
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } placeholder: {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.sonexSurfaceElevated.opacity(0.3))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 40))
                            .foregroundStyle(Color.sonexMilk.opacity(0.5))
                    }
            }
            .frame(width: 200, height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    Text(vinyl.title)
                        .font(.title2)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.sonexMilk)
                    
                    if vinyl.releaseEdition != .standard {
                        Text("NM/NM")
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
            }
        }
    }
    
    @ViewBuilder
    private func detailsSection(for vinyl: VinylEntry) -> some View {
        VStack(spacing: 0) {
            
            if let pressing = vinyl.pressing, !pressing.isEmpty,
               let matrixCode = vinyl.matrixCode, !matrixCode.isEmpty,
               let catalogNumber = vinyl.catalogNumber, !catalogNumber.isEmpty
            {
                sectionHeader("DETAILS")
                VStack(spacing: 0){
                    detailRow(title: "PRESSING", value: pressing)
                    detailRow(title: "MATRIX CODE", value: matrixCode)
                    detailRow(title: "CATALOG NUMBER", value: catalogNumber)
                    detailRow(title: "MATRIX / RUNOUT", value: "\(matrixCode)", isLast: true)
                }
                .background(Color.sonexMilk.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
    
    @ViewBuilder
    private func albumInfoSection(for vinyl: VinylEntry) -> some View {
        HStack(spacing: 8) {
            if let label = vinyl.label, !label.isEmpty {
                Text("\(label)")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
                
            if let year = vinyl.year {
                HStack(spacing: 16) {
                    Text(String(year)) // not "2,021" (BUG-37)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
            }
            
            
                    
                    Text("Electronic, Hip Hop, Funk/Soul")
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                }
            }
        }
    }
    
    @ViewBuilder
    private func settingsSection(for vinyl: VinylEntry) -> some View {
        VStack(spacing: 0) {
            sectionHeader("SETTINGS")
            
            VStack(spacing: 0) {
                settingsRow(title: "STORED IN", value: crateName, action: {})

                if !registrationData.isWishlist {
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
                        Text("$\(Int(askingPrice))")
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundStyle(Color.sonexAccent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.sonexAccent.opacity(0.2))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.sonexMilk.opacity(0.1))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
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
                    .foregroundStyle(Color.sonexAccent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color.sonexMilk.opacity(0.1))
    }
    
    @ViewBuilder
    private var confirmButton: some View {
        Button(action: {
            confirmRegistration()
        }) {
            HStack {
                if isConfirming {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexMilk))
                        .scaleEffect(0.8)
                } else {
                    Text(hasTagHash && !registrationData.tagAlreadyEncoded ? "Write Spin Tag" : "Done")
                        .fontWeight(.semibold)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .foregroundStyle(Color.sonexMilk)
            .background(hasTagHash ? Color.sonexError : Color.sonexAccent)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .disabled(isConfirming)
        .padding(.horizontal)
    }
    
    @ViewBuilder
    private var errorView: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 48))
                .foregroundStyle(Color.sonexError)
            
            Text("Failed to load vinyl entry")
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)
            
            if let error = errorMessage {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            
            Button("Try Again") {
                Task {
                    await loadRegisteredVinyl()
                }
            }
            .buttonStyle(.bordered)
            .tint(.sonexAccent)
        }
        .padding()
    }
    
    @ViewBuilder
    private var noAlbumView: some View {
        VStack(spacing: 24) {
            Image(systemName: "vinyl.circle")
                .font(.system(size: 48))
                .foregroundStyle(Color.sonexAccent)
            
            VStack(spacing: 8) {
                Text("No Album Found")
                    .font(.headline)
                    .foregroundStyle(Color.sonexMilk)
                
                Text("This NFC tag is not associated with any album in your collection.")
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            
            confirmButton
        }
        .padding()
    }
    
    private func loadRegisteredVinyl() async {
        isLoading = true
        errorMessage = nil
        // BUG-48: the destination is known from the flow, never assumed.
        crateName = registrationData.isWishlist ? "Wishlist" : "Unsorted"

        // The record PricingView just saved. Wishlist adds and records added
        // without a tag have nothing to look up or write.
        if let vinyl = registrationData.registeredVinyl {
            hasTagHash = !registrationData.isWishlist && vinyl.nfcTagHash != nil
            isLoading = false
            return
        }

        do {
            guard let tagHash = registrationData.nfcTagHash else {
                throw NSError(domain: "ConfirmationView", code: 1, userInfo: [NSLocalizedDescriptionKey: "No NFC tag hash found"])
            }
            let vinyl = try await dbManager.checkNFCTagRegistration(tagHash: tagHash)
            registrationData.registeredVinyl = vinyl
            hasTagHash = vinyl != nil
        } catch {
            errorMessage = error.localizedDescription
            hasTagHash = false
        }
        isLoading = false
    }

    private func confirmRegistration() {
        // Nothing to write (wishlist, or no tag): finish the flow.
        if !hasTagHash {
            if let vinyl = registrationData.registeredVinyl { onComplete(vinyl) } else { dismiss() }
            return
        }
        
        guard let vinyl = registrationData.registeredVinyl,
              let tagHash = vinyl.nfcTagHash else { return }
        
        // A pre-encoded tag already holds its link (it may be locked).
        if registrationData.tagAlreadyEncoded {
            onComplete(vinyl)
            return
        }

        isConfirming = true

        Task {
            do {
                // Write the Sonex URL to the NFC tag
                let sonexURL = SpinTag.url(for: tagHash)
                try await nfcManager.writeURL(sonexURL, to: tagHash)
                
                await MainActor.run {
                    isConfirming = false
                    onComplete(vinyl)
                }
            } catch {
                await MainActor.run {
                    errorMessage = "Failed to write URL to NFC tag: \(error.localizedDescription)"
                    isConfirming = false
                }
            }
        }
    }
}
