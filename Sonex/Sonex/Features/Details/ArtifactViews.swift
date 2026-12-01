//
//  ArtifactViews.swift
//  Sonex
//
//  Record artifacts in Album Details (Nov 21): one row per artifact, oldest
//  first, and the half sheet that adds a note and/or photo.
//

import SwiftUI
import SonexShared

struct ArtifactRow: View {
    let artifact: Artifact
    let canDelete: Bool
    let onDelete: () -> Void

    @State private var showingPhoto = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: artifact.kind == .system ? "arrow.left.arrow.right" : "note.text")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(artifact.kind == .system ? Color.sonexAccent : Color.sonexMilk.opacity(0.7))
                .frame(width: 28, height: 28)
                .background(Color.sonexMilk.opacity(0.08), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(artifact.kind == .system ? (artifact.title ?? "Exchanged").uppercased() : "NOTE")
                        .font(.caption2)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                    Spacer()
                    if let date = artifact.createdDate {
                        Text(date.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption2)
                            .foregroundStyle(Color.sonexMilk.opacity(0.5))
                    }
                }
                if let body = artifact.body, !body.isEmpty {
                    Text(body)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let url = artifact.imageUrl {
                    Button { showingPhoto = true } label: {
                        CachedAsyncImageView(url: url) {
                            Rectangle().fill(Color.sonexSurfaceElevated.opacity(0.3))
                        }
                        .scaledToFill()
                        .frame(width: 120, height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Artifact photo")
                }
            }

            if canDelete {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(Color.sonexError)
                        .padding(6)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Delete artifact")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .fullScreenCover(isPresented: $showingPhoto) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                CachedAsyncImageView(url: artifact.imageUrl) { ProgressView().tint(Color.sonexMilk) }
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button { showingPhoto = false } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title)
                        .foregroundStyle(Color.sonexMilk)
                        .padding()
                }
                .accessibilityLabel("Close")
            }
        }
    }
}

/// Half sheet: a message, an optional photo (camera or library), Save.
struct AddArtifactSheet: View {
    let vinyl: VinylEntry
    let onAdded: (Artifact) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var photo: UIImage?
    @State private var showingPhotoFlow = false
    @State private var isSaving = false
    @State private var error: String?
    @FocusState private var messageFocused: Bool

    private var canSave: Bool {
        !isSaving && (photo != nil || !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && message.count <= 1000
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("\(vinyl.title) · \(vinyl.artist)")
                            .font(.subheadline)
                            .foregroundStyle(Color.sonexMilk.opacity(0.7))
                            .lineLimit(1)

                        TextField("Where you found it, an insert, a signature…", text: $message, axis: .vertical)
                            .lineLimit(3...8)
                            .focused($messageFocused)
                            .padding(12)
                            .background(Color.sonexMilk.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(Color.sonexMilk)

                        if message.count > 900 {
                            Text("\(message.count) / 1000")
                                .font(.caption2)
                                .foregroundStyle(message.count > 1000 ? Color.sonexError : Color.sonexMilk.opacity(0.5))
                        }

                        if let photo {
                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: photo)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 220)
                                    .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                                Button { self.photo = nil } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(Color.sonexMilk, Color.sonexEspresso.opacity(0.7))
                                        .padding(6)
                                }
                                .accessibilityLabel("Remove photo")
                            }
                        }

                        Button { showingPhotoFlow = true } label: {
                            Label(photo == nil ? "Take or Upload a Photo" : "Replace Photo", systemImage: "camera")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.sonexAccent)
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Add Artifact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.sonexMilk)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView().tint(Color.sonexAccent)
                    } else {
                        Button("Save") { Task { await save() } }
                            .fontWeight(.semibold)
                            .disabled(!canSave)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .photoCaptureFlow(
            isPresented: $showingPhotoFlow,
            options: PhotoCaptureOptions(title: "Artifact Photo", cameraHint: "Take a photo", crop: nil)
        ) { image in
            photo = image
        }
        .errorAlert($error)
        .interactiveDismissDisabled(isSaving)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let artifact = try await SonexDBManager.shared.addArtifact(vinylId: vinyl.id, body: message, image: photo)
            onAdded(artifact)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
