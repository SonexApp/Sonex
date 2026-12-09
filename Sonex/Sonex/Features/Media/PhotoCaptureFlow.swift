//
//  PhotoCaptureFlow.swift
//  Sonex
//
//  One way to get a photo from the user (Nov 21): "Take Photo" (Sonex
//  camera) or "Choose from Library" (PhotosPicker, no library permission
//  needed), then an optional square / circle crop. Used for album covers,
//  profile photos and record artifacts.
//

import PhotosUI
import SwiftUI
import UIKit

struct PhotoCaptureOptions {
    var title = "Add Photo"
    var cameraHint = "Take a photo"
    /// nil = no crop step (artifact photos keep their shape).
    var crop: CropShape? = .square
    /// Adds a "Remove Photo" choice to the same dialog when set.
    var onRemove: (() -> Void)? = nil
}

private struct PhotoCaptureFlowModifier: ViewModifier {
    @Binding var isPresented: Bool
    let options: PhotoCaptureOptions
    let onImage: (UIImage) -> Void

    private enum Stage: Identifiable {
        case camera, crop(UIImage)
        var id: String {
            switch self {
            case .camera: return "camera"
            case .crop(let image): return "crop-\(ObjectIdentifier(image).hashValue)"
            }
        }
    }

    @State private var stage: Stage?
    @State private var showingLibrary = false
    @State private var libraryItem: PhotosPickerItem?

    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(options.title, isPresented: $isPresented, titleVisibility: .visible) {
                if cameraAvailable {
                    Button("Take Photo") { stage = .camera }
                }
                Button("Choose from Library") { showingLibrary = true }
                if let onRemove = options.onRemove {
                    Button("Remove Photo", role: .destructive, action: onRemove)
                }
                Button("Cancel", role: .cancel) {}
            }
            .photosPicker(isPresented: $showingLibrary, selection: $libraryItem, matching: .images)
            .onChange(of: libraryItem) { _, item in
                guard let item else { return }
                libraryItem = nil
                Task {
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data) else { return }
                    deliver(image)
                }
            }
            .fullScreenCover(item: $stage) { stage in
                switch stage {
                case .camera:
                    AlbumCoverCameraView(
                        instruction: options.cameraHint,
                        onCapture: { image in
                            self.stage = nil
                            // Let the camera cover close before the crop opens.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { deliver(image) }
                        },
                        onCancel: { self.stage = nil }
                    )
                    .ignoresSafeArea()
                case .crop(let image):
                    ImageCropView(
                        image: image,
                        shape: options.crop ?? .square,
                        onCancel: { self.stage = nil },
                        onCrop: { result in
                            self.stage = nil
                            onImage(result)
                        }
                    )
                }
            }
    }

    private func deliver(_ image: UIImage) {
        if options.crop != nil {
            stage = .crop(image)
        } else {
            onImage(image)
        }
    }
}

extension View {
    /// Shows Take Photo / Choose from Library when `isPresented` turns true,
    /// then crops (if `options.crop` is set) and calls `onImage`.
    func photoCaptureFlow(isPresented: Binding<Bool>,
                          options: PhotoCaptureOptions = PhotoCaptureOptions(),
                          onImage: @escaping (UIImage) -> Void) -> some View {
        modifier(PhotoCaptureFlowModifier(isPresented: isPresented, options: options, onImage: onImage))
    }
}
