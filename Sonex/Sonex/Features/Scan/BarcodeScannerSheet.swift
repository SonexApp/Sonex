//
//  BarcodeScannerSheet.swift
//  Sonex
//
//  SNX-92 (owner, Dec 2): scan the retail barcode on a sleeve from the Tap
//  tab. The number can also be typed, for worn barcodes or no camera access.
//

import AVFoundation
import SwiftUI
import SonexShared

struct BarcodeScannerSheet: View {
    /// A complete, valid barcode (`RetailBarcode`).
    let onBarcode: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var cameraProblem: String?
    @State private var hasFinished = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    if let cameraProblem {
                        Label(cameraProblem, systemImage: "camera.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.sonexMilk.opacity(0.8))
                            .multilineTextAlignment(.center)
                            .padding(24)
                    } else {
                        CodeScannerView(types: [.ean13, .ean8], onCode: finish,
                                        onFailure: { cameraProblem = $0 })
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(Color.sonexAccent, lineWidth: 3)
                            .frame(width: 270, height: 130)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 20))

                Text(cameraProblem == nil ? "Point the camera at the barcode on the back of the sleeve."
                                          : "Type the numbers printed under the barcode.")
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.8))
                    .multilineTextAlignment(.center)

                HStack(spacing: 10) {
                    TextField("Or type the numbers", text: $typed)
                        .keyboardType(.numberPad)
                        .sonexFieldStyle()
                    Button("Search") { finish(typed) }
                        .font(.headline)
                        .foregroundStyle(Color.sonexEspresso)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 48)
                        .background(Color.sonexNeon.opacity(canSearch ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 12))
                        .disabled(!canSearch)
                }
                if typed.filter(\.isNumber).count >= 12 && !canSearch {
                    Text("That number doesn't check out. Compare it with the sleeve.")
                        .font(.caption)
                        .foregroundStyle(Color.sonexWarning)
                }
            }
            .padding(16)
            .background(Color.sonexBackground)
            .navigationTitle("Scan Barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.sonexMilk)
                }
            }
        }
    }

    private var canSearch: Bool { RetailBarcode.normalize(typed) != nil }

    /// Reports once; a misread (bad check digit) is ignored and scanning goes on.
    private func finish(_ code: String) {
        guard !hasFinished, let barcode = RetailBarcode.normalize(code) else { return }
        hasFinished = true
        onBarcode(barcode)
    }
}
