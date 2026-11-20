//
//  TermsViews.swift
//  Sonex
//
//  SNX-28 (REQ-27, CR-001): Terms of Service + Privacy Policy consent.
//    • TermsConsentRow — the checkbox on the sign-up form.
//    • TermsAcceptanceView — shown after sign-in when the accepted version is
//      older than SonexLinks.termsVersion (existing users, or updated terms).
//

import SwiftUI

/// "I agree to the Terms of Service and Privacy Policy", with both linked.
struct TermsConsentRow: View {
    @Binding var isAccepted: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                isAccepted.toggle()
            } label: {
                Image(systemName: isAccepted ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isAccepted ? Color.sonexAccent : Color.sonexMilk.opacity(0.6))
            }
            .accessibilityLabel("Agree to the Terms of Service and Privacy Policy")
            .accessibilityValue(isAccepted ? "Checked" : "Not checked")

            Text("I agree to the [Terms of Service](\(SonexLinks.termsURL.absoluteString)) and [Privacy Policy](\(SonexLinks.privacyURL.absoluteString)).")
                .font(.footnote)
                .foregroundStyle(Color.sonexMilk.opacity(0.75))
                .tint(Color.sonexAccent)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Blocks the app until the current Terms + Privacy Policy are accepted.
/// Signing out is always possible.
struct TermsAcceptanceView: View {
    let onAccepted: () -> Void

    @State private var isAccepted = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    private let db = SonexDBManager.shared

    var body: some View {
        ZStack {
            SonexBackdrop()
            VStack(spacing: 24) {
                Spacer()
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.sonexAccent)
                Text("Terms & Privacy")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk)
                Text("To keep using Sonex, please review and accept our Terms of Service and Privacy Policy.")
                    .font(.body)
                    .foregroundStyle(Color.sonexMilk.opacity(0.75))
                    .multilineTextAlignment(.center)

                TermsConsentRow(isAccepted: $isAccepted)

                Button {
                    Task { await accept() }
                } label: {
                    Group {
                        if isSaving { ProgressView().tint(Color.sonexEspresso) } else { Text("Continue") }
                    }
                    .font(.headline)
                    .foregroundStyle(Color.sonexEspresso)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(isAccepted ? Color.sonexAccent : Color.sonexAccent.opacity(0.4),
                                in: RoundedRectangle(cornerRadius: 12))
                }
                .disabled(!isAccepted || isSaving)

                Button("Sign Out") {
                    Task { try? await db.signOutFromApp() }
                }
                .foregroundStyle(Color.sonexMilk.opacity(0.7))
                Spacer()
            }
            .padding(.horizontal, 32)
        }
        .errorAlert($errorMessage, title: "Couldn't save")
        .interactiveDismissDisabled()
    }

    private func accept() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await db.acceptTerms()
            onAccepted()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
