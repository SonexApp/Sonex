//
//  CoverSelectionView.swift
//  Sonex
//
//  Cover art picker step — sits between Album Info and Grading.
//  Fetches every release in the same MusicBrainz release group as the
//  matched release and surfaces the ones that have artwork on the
//  Cover Art Archive so the user can pick the right pressing image.
//

import SwiftUI
import SonexShared

struct CoverSelectionView: View {
    @Bindable var registrationData: VinylRegistrationData

    // MARK: State
    @State private var coverOptions: [ReleaseCoverOption] = []
    @State private var isLoading = false
    @State private var loadingError: String?
    @State private var selectedOption: ReleaseCoverOption?
    @State private var musicBrainzManager = MusicBrainzAPIManager.shared

    // Three columns, square cells
    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    headerSection
                    
                    if isLoading {
                        loadingSection
                    } else if let error = loadingError {
                        errorSection(message: error)
                    } else if coverOptions.isEmpty {
                        noArtworkSection
                    } else {
                        coverGridSection
                    }
                    
                    Spacer(minLength: 120)
                }
                .padding(.vertical, 24)
            }

            bottomButtonSection
        }
        .task {
            await loadCoverOptions()
        }
    }
}

// MARK: - View Components
extension CoverSelectionView {

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SELECT ALBUM COVER")
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("Choose the pressing art that matches your record. All options are sourced from the MusicBrainz Cover Art Archive.")
                .font(.caption2)
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 32)
        .padding(.top, 8)
    }

    // MARK: Loading
    private var loadingSection: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.4)
                .tint(Color.sonexMilk)
            Text("Fetching available artwork…")
                .font(.subheadline)
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }

    // MARK: Error
    private func errorSection(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(Color.sonexWarning)
            Text("Couldn't load artwork")
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)
            Text(message)
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.6))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Try Again") {
                Task { await loadCoverOptions() }
            }
            .font(.subheadline)
            .fontWeight(.medium)
            .foregroundStyle(Color.sonexAccent)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    // MARK: No Artwork
    private var noArtworkSection: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.slash")
                .font(.system(size: 40))
                .foregroundStyle(Color.sonexMilk.opacity(0.4))
            Text("No artwork found")
                .font(.headline)
                .foregroundStyle(Color.sonexMilk.opacity(0.8))
            Text("No cover art is available on the Cover Art Archive for this release. You can skip this step and add artwork later.")
                .font(.caption)
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    // MARK: Cover Grid
    private var coverGridSection: some View {
        VStack(spacing: 12) {
            // Count badge
            HStack {
                Text("\(coverOptions.count) option\(coverOptions.count == 1 ? "" : "s") found")
                    .font(.caption2)
                    .foregroundStyle(Color.sonexMilk.opacity(0.5))
                Spacer()
            }
            .padding(.horizontal, 32)

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(coverOptions) { option in
                    CoverOptionCell(
                        option: option,
                        isSelected: selectedOption?.id == option.id
                    ) {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            // Tapping the already-selected option deselects it
                            if selectedOption?.id == option.id {
                                selectedOption = nil
                            } else {
                                selectedOption = option
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 32)
        }
    }

    // MARK: Bottom Buttons
    private var bottomButtonSection: some View {
        VStack(spacing: 0) {
            Divider()
                .background(Color.sonexMilk.opacity(0.2))

            VStack(spacing: 12) {
                // Collection type choice — primary action pair
                HStack(spacing: 12) {
                    // Add to Collection
                    Button {
                        registrationData.isWishlist = false
                        commitSelectionAndAdvance()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.subheadline)
                            Text("Add to Collection")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .foregroundStyle(Color.sonexBackground)
                        .background(Color.sonexAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    // Add to Wishlist
                    Button {
                        registrationData.isWishlist = true
                        commitSelectionAndAdvance()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "heart.fill")
                                .font(.subheadline)
                            Text("Wishlist")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .foregroundStyle(Color.sonexMilk)
                        .background(Color.pink.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }

                // Back button
                Button {
                    registrationData.previousStep()
                } label: {
                    Text("Back")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 16)
        }
    }
}

// MARK: - Logic
extension CoverSelectionView {

    private func loadCoverOptions() async {
        guard let releaseId = registrationData.musicBrainzId else {
            // No release ID — nothing to fetch
            return
        }

        isLoading = true
        loadingError = nil

        do {
            let options = try await musicBrainzManager.fetchCoverOptions(releaseId: releaseId)
            coverOptions = options

            // Pre-select the first result if the user hasn't made a choice yet
            // and there's no existing cover art already stored.
            if selectedOption == nil, registrationData.coverArtUrl == nil,
               let first = options.first {
                selectedOption = first
            }

            // If we already have a stored URL, try to pre-select the matching option
            if let existing = registrationData.coverArtUrl,
               let match = options.first(where: { $0.coverArtUrl == existing }) {
                selectedOption = match
            }
        } catch {
            loadingError = error.localizedDescription
        }

        isLoading = false
    }

    private func commitSelectionAndAdvance() {
        if let chosen = selectedOption {
            registrationData.coverArtUrl = chosen.coverArtUrl
        }
        // If the user tapped Skip, coverArtUrl remains whatever it was (nil or a
        // value set earlier in the flow).
        registrationData.nextStep()
    }
}

// MARK: - Cover Option Cell

private struct CoverOptionCell: View {
    let option: ReleaseCoverOption
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .bottomTrailing) {
                AsyncImage(url: URL(string: option.coverArtUrl)) { phase in
                    switch phase {
                    case .empty:
                        ZStack {
                            Color.sonexSurface
                            ProgressView().tint(Color.sonexMilk.opacity(0.6))
                        }
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure:
                        ZStack {
                            Color.sonexSurface
                            Image(systemName: "photo")
                                .foregroundStyle(Color.sonexMilk.opacity(0.3))
                        }
                    @unknown default:
                        Color.sonexSurface
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: CoverStyle.cornerRadius)
                        .strokeBorder(
                            isSelected ? Color.sonexAccent : Color.sonexMilk.opacity(0.15),
                            lineWidth: isSelected ? 3 : 1
                        )
                )

                // Checkmark badge
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color.sonexAccent)
                        .background(Color.black.clipShape(Circle()))
                        .padding(6)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Preview
#Preview {
    @Previewable @State var sample = VinylRegistrationData()
    NavigationStack {
        ZStack {
            SonexBackdrop()
            CoverSelectionView(registrationData: sample)
        }
    }
}
