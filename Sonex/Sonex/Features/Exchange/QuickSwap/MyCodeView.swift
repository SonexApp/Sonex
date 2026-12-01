//
//  MyCodeView.swift
//  Sonex
//
//  SNX-83c: the buyer's profile code for Quick Swap. The QR holds
//  https://sonex-app.com/u/<token>, a 5-minute single-use token, never the
//  user id, so a screenshot can't be used later. It refreshes itself before
//  it expires and right after a seller uses it. Screen brightness goes up
//  while it's shown.
//

import SwiftUI
import SonexShared

struct MyCodeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var token: ReceiveToken?
    @State private var errorMessage: String?
    @State private var savedBrightness: CGFloat?
    @State private var refreshCount = 0
    private let db = SonexDBManager.shared

    /// Refresh a little before the server's 5-minute expiry.
    private let refreshInterval: Duration = .seconds(270)

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                VStack(spacing: 20) {
                    Text("Show this to the seller")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk)
                    Text("They scan it to send you the records in a Quick Swap. You'll confirm before anything happens.")
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    codeCard

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(Color.sonexError)
                            .multilineTextAlignment(.center)
                        Button("Try Again") { refreshCount += 1 }
                            .foregroundStyle(Color.sonexAccent)
                    } else {
                        Label("Refreshes every few minutes · works once", systemImage: "lock.rotation")
                            .font(.caption)
                            .foregroundStyle(Color.sonexMilk.opacity(0.5))
                    }
                }
                .padding()
            }
            .navigationTitle("My Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Color.sonexMilk)
                }
            }
        }
        .task(id: refreshCount) {
            while !Task.isCancelled {
                await loadToken()
                try? await Task.sleep(for: refreshInterval)
            }
        }
        // A seller just used this code: show a fresh one.
        .onReceive(NotificationCenter.default.publisher(for: .liveUserChange)) { note in
            guard let change = note.object as? LiveChange, change.table == .exchanges, change.op == "insert" else { return }
            refreshCount += 1
        }
        .onAppear { raiseBrightness() }
        .onDisappear { restoreBrightness() }
    }

    private var codeCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24)
                .fill(Color.white)
                .frame(width: 290, height: 290)
            if let token, let image = QRCodeImage.make(ReceiveCodeLink.url(for: token.token)) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 250, height: 250)
                    .accessibilityLabel("Your Sonex code")
            } else {
                ProgressView().tint(Color.sonexEspresso)
            }
        }
    }

    private func loadToken() async {
        do {
            token = try await db.createReceiveToken()
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            token = nil
            errorMessage = error.localizedDescription
        }
    }

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    private func raiseBrightness() {
        guard let screen, savedBrightness == nil else { return }
        savedBrightness = screen.brightness
        screen.brightness = 1
    }

    private func restoreBrightness() {
        guard let screen, let saved = savedBrightness else { return }
        screen.brightness = saved
        savedBrightness = nil
    }
}
