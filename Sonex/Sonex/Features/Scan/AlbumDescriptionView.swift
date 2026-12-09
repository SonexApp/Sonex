//
//  AlbumDescriptionView.swift
//  Sonex
//
//  Step 3b of the registration flow (owned items only).
//  Collects the physical description of the record:
//  format, number of discs, gatefold, vinyl color/pattern, and release edition.
//

import SwiftUI
import SonexShared

struct AlbumDescriptionView: View {
    @Bindable var registrationData: VinylRegistrationData

    // Local state for disc stepper
    @State private var discCountProxy: Double = 1

    private let formats = ["LP", "EP", "Single", "Compilation", "Soundtrack", "Box Set", "Other"]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 28) {
                    albumHeader
                    formatSection
                    physicalSection
                    releaseEditionSection
                    Spacer(minLength: 100)
                }
                .padding(.vertical, 24)
            }

            bottomBar
        }
        .onAppear {
            discCountProxy = Double(registrationData.discCount)
        }
    }

    // MARK: - Album Header

    private var albumHeader: some View {
        HStack(spacing: 14) {
            if let url = registrationData.coverArtUrl.flatMap(URL.init) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: { coverPlaceholder }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
            } else {
                coverPlaceholder
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(registrationData.title)
                    .font(.headline)
                    .foregroundStyle(Color.sonexMilk)
                    .lineLimit(1)
                Text(registrationData.artist)
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var coverPlaceholder: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.sonexSurface)
            .frame(width: 56, height: 56)
            .overlay {
                Image(systemName: "music.note")
                    .foregroundStyle(Color.sonexMilk.opacity(0.4))
            }
    }

    // MARK: - Format

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("FORMAT")

            // Format chips
            FlowLayout(spacing: 8) {
                ForEach(formats, id: \.self) { fmt in
                    Button {
                        registrationData.format = fmt
                    } label: {
                        Text(fmt)
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(registrationData.format == fmt ? Color.sonexBackground : Color.sonexMilk)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(registrationData.format == fmt ? Color.sonexAccent : Color.sonexSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                    }
                }
            }

            // Record size
            sectionLabel("RECORD SIZE")
                .padding(.top, 8)

            HStack(spacing: 8) {
                ForEach(VinylRegistrationData.VinylSize.allCases, id: \.self) { size in
                    Button {
                        registrationData.vinylSize = size.rawValue
                    } label: {
                        Text(size.displayName)
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(registrationData.vinylSize == size.rawValue ? Color.sonexBackground : Color.sonexMilk)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(registrationData.vinylSize == size.rawValue ? Color.sonexAccent : Color.sonexSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Physical Details

    private var physicalSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionLabel("PHYSICAL DETAILS")

            // Disc count stepper
            HStack {
                Text("Number of Discs")
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk)
                Spacer()
                HStack(spacing: 16) {
                    Button {
                        if registrationData.discCount > 1 {
                            registrationData.discCount -= 1
                        }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(registrationData.discCount > 1 ? Color.sonexAccent : Color.sonexMilk.opacity(0.3))
                    }
                    .disabled(registrationData.discCount <= 1)

                    Text("\(registrationData.discCount)")
                        .font(.headline)
                        .foregroundStyle(Color.sonexMilk)
                        .frame(minWidth: 28)
                        .multilineTextAlignment(.center)

                    Button {
                        if registrationData.discCount < 10 {
                            registrationData.discCount += 1
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Color.sonexAccent)
                    }
                }
            }
            .padding(16)
            .background(Color.sonexSurface)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            // Gatefold toggle
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Gatefold Sleeve")
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexMilk)
                    Text("Opens like a book with inner artwork")
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.45))
                }
                Spacer()
                Toggle("", isOn: $registrationData.isGatefold)
                    .toggleStyle(SwitchToggleStyle(tint: Color.sonexAccent))
                    .labelsHidden()
            }
            .padding(16)
            .background(Color.sonexSurface)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            // Vinyl color
            VStack(alignment: .leading, spacing: 8) {
                Text("VINYL COLOR")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))

                TextField("e.g. Black, Translucent Red, Marble", text: $registrationData.vinylColor)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.sonexSurface)
                    .foregroundStyle(Color.sonexMilk)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            // Vinyl pattern / special pressing notes
            VStack(alignment: .leading, spacing: 8) {
                Text("PRESSING NOTES (optional)")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))

                TextField("e.g. Splatter, Picture Disc, 180g", text: $registrationData.pressing)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.sonexSurface)
                    .foregroundStyle(Color.sonexMilk)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Release Edition

    private var releaseEditionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("RELEASE EDITION")

            HStack(spacing: 8) {
                ForEach(VinylRegistrationData.ReleaseEdition.allCases, id: \.self) { edition in
                    Button {
                        registrationData.releaseEdition = edition
                    } label: {
                        Text(edition.displayName.capitalized)
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(registrationData.releaseEdition == edition ? Color.sonexBackground : Color.sonexMilk)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(registrationData.releaseEdition == edition ? Color.sonexAccent : Color.sonexSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                    }
                }
            }

            if registrationData.releaseEdition == .limitedEdition || registrationData.releaseEdition == .reissue {
                VStack(alignment: .leading, spacing: 8) {
                    Text("EDITION NOTES")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))

                    TextField("Describe the edition…", text: $registrationData.editionNotes)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color.sonexSurface)
                        .foregroundStyle(Color.sonexMilk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                .animation(.easeInOut(duration: 0.25), value: registrationData.releaseEdition)
            }
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Helpers

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .fontWeight(.bold)
            .foregroundStyle(Color.sonexMilk.opacity(0.55))
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        VStack(spacing: 12) {
            Button {
                registrationData.nextStep()
            } label: {
                Text("Continue to Grading")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .foregroundStyle(Color.sonexBackground)
                    .background(Color.sonexAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                registrationData.previousStep()
            } label: {
                Text("Back")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(Color.sonexBackground)
    }
}

// MARK: - FlowLayout (wrapping chip row)

/// A simple horizontal-wrapping layout for the format chips.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxY: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width && x > 0 {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            maxY = max(maxY, y + rowHeight)
            x += size.width + spacing
        }
        return CGSize(width: width, height: maxY)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}

#Preview {
    @Previewable @State var sample: VinylRegistrationData = {
        let d = VinylRegistrationData()
        d.title = "Rumours"
        d.artist = "Fleetwood Mac"
        d.format = "LP"
        return d
    }()
    ZStack {
        SonexBackdrop()
        AlbumDescriptionView(registrationData: sample)
    }
}
