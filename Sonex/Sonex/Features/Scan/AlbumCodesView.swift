//
//  AlbumCodesView.swift
//  Sonex
//
//  Step 3a of the registration flow (owned items only).
//  Collects the identifying codes printed on a vinyl record:
//  catalog number, runout / matrix inscriptions, and barcode.
//

import SwiftUI
import SonexShared

struct AlbumCodesView: View {
    @Bindable var registrationData: VinylRegistrationData
    @FocusState private var focusedField: CodeField?

    enum CodeField: Hashable {
        case catalog, runoutA, runoutB, barcode
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 28) {
                    albumHeader
                    instructionCard
                    codesForm
                    Spacer(minLength: 100)
                }
                .padding(.vertical, 24)
            }

            bottomBar
        }
        .onTapGesture { focusedField = nil }
    }

    // MARK: - Album Header

    private var albumHeader: some View {
        HStack(spacing: 14) {
            if let url = registrationData.coverArtUrl.flatMap(URL.init) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    coverPlaceholder
                }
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

    // MARK: - Instruction card

    private var instructionCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Color.sonexAccent)
                .font(.title3)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text("Where to find these codes")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.sonexMilk)

                Text("The catalog number is printed on the label and sleeve. Runout inscriptions are etched in the dead-wax area near the label on each side of the record. The barcode is on the back of the sleeve.")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.55))
            }
        }
        .padding(16)
        .background(Color.sonexSurface.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 24)
    }

    // MARK: - Form

    private var codesForm: some View {
        VStack(spacing: 20) {
            // Catalog number (optional; never pre-filled from search)
            codeField(
                label: "CATALOG NUMBER",
                placeholder: "e.g. CHESS-1234",
                text: $registrationData.catalogNumber,
                field: .catalog,
                keyboard: .default
            )

            Divider().background(Color.sonexMilk.opacity(0.1)).padding(.horizontal, 24)

            // Runout A
            codeField(
                label: "RUNOUT / MATRIX — SIDE A",
                placeholder: "Inscription etched on Side A",
                text: $registrationData.matrixCode,
                field: .runoutA,
                keyboard: .default
            )

            // Runout B
            codeField(
                label: "RUNOUT / MATRIX — SIDE B",
                placeholder: "Inscription etched on Side B",
                text: $registrationData.runoutB,
                field: .runoutB,
                keyboard: .default
            )

            Divider().background(Color.sonexMilk.opacity(0.1)).padding(.horizontal, 24)

            // Barcode
            codeField(
                label: "BARCODE",
                placeholder: "Numbers below the barcode",
                text: $registrationData.barcode,
                field: .barcode,
                keyboard: .numbersAndPunctuation
            )
        }
    }

    private func codeField(
        label: String,
        placeholder: String,
        text: Binding<String>,
        field: CodeField,
        keyboard: UIKeyboardType
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(Color.sonexMilk.opacity(0.6))

            TextField(placeholder, text: text)
                .focused($focusedField, equals: field)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.sonexSurface)
                .foregroundStyle(Color.sonexMilk)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            focusedField == field ? Color.sonexAccent.opacity(0.7) : Color.clear,
                            lineWidth: 1.5
                        )
                )
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 12) {
            Button {
                focusedField = nil
                registrationData.nextStep()
            } label: {
                Text("Continue")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .foregroundStyle(Color.sonexBackground)
                    .background(Color.sonexAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                focusedField = nil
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

#Preview {
    @Previewable @State var sample: VinylRegistrationData = {
        let d = VinylRegistrationData()
        d.title = "Kind of Blue"
        d.artist = "Miles Davis"
        d.catalogNumber = "CL 1355"
        return d
    }()
    ZStack {
        SonexBackdrop()
        AlbumCodesView(registrationData: sample)
    }
}
