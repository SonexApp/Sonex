//
//  ImageCropView.swift
//  Sonex
//
//  Square / circle cropper for album covers (SNX-72) and profile photos
//  (SNX-71). Replaces the UIKit crop screen, which showed the photo at its
//  full pixel size (a zoomed-in blur on device, Nov 21), ignored the camera
//  photo's orientation when cropping, and let the box go non-square.
//
//  The crop box is fixed in the middle; the photo is pinched and dragged
//  under it and always covers it. The result is a square image (a circle
//  crop is displayed clipped, the file stays square).
//

import SwiftUI
import UIKit

enum CropShape { case square, circle }

struct ImageCropView: View {
    let shape: CropShape
    let onCancel: () -> Void
    let onCrop: (UIImage) -> Void

    /// Upright and capped at 2400 px, so orientation is baked in and the
    /// on-screen preview stays light.
    private let image: UIImage

    @State private var zoom: CGFloat = 1
    @State private var committedZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero

    /// Longest side of the saved image.
    private let outputSize: CGFloat = 1200

    init(image: UIImage, shape: CropShape, onCancel: @escaping () -> Void, onCrop: @escaping (UIImage) -> Void) {
        self.image = image.scaledToFit(2400)
        self.shape = shape
        self.onCancel = onCancel
        self.onCrop = onCrop
    }

    var body: some View {
        GeometryReader { geo in
            let side = max(120, min(geo.size.width - 32, geo.size.height - 240))
            let baseScale = max(side / image.size.width, side / image.size.height)

            ZStack {
                Color.black.ignoresSafeArea()

                Image(uiImage: image)
                    .resizable()
                    .frame(width: image.size.width * baseScale * zoom,
                           height: image.size.height * baseScale * zoom)
                    .offset(offset)

                CropMask(side: side, shape: shape)
                    .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { value in
                        offset = clamped(CGSize(width: committedOffset.width + value.translation.width,
                                                height: committedOffset.height + value.translation.height),
                                         side: side, baseScale: baseScale)
                    }
                    .onEnded { _ in committedOffset = offset }
                    .simultaneously(with:
                        MagnifyGesture()
                            .onChanged { value in
                                zoom = min(5, max(1, committedZoom * value.magnification))
                                offset = clamped(offset, side: side, baseScale: baseScale)
                            }
                            .onEnded { _ in
                                committedZoom = zoom
                                committedOffset = offset
                            }
                    )
            )
            .overlay(alignment: .top) { topBar }
            .overlay(alignment: .bottom) {
                VStack(spacing: 14) {
                    Text("Pinch and drag to fit")
                        .font(.footnote)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                    Button {
                        onCrop(cropped(side: side, baseScale: baseScale))
                    } label: {
                        Text("Use Photo")
                            .font(.headline)
                            .foregroundStyle(Color.sonexEspresso)
                            .frame(width: 180, height: 50)
                            .background(Color.sonexAccent, in: Capsule())
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .statusBarHidden()
    }

    private var topBar: some View {
        HStack {
            Button("Cancel", action: onCancel)
            Spacer()
            Button("Reset") {
                withAnimation(.spring(response: 0.3)) {
                    zoom = 1; committedZoom = 1
                    offset = .zero; committedOffset = .zero
                }
            }
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(Color.sonexMilk)
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    /// Keeps the photo covering the whole crop box.
    private func clamped(_ proposed: CGSize, side: CGFloat, baseScale: CGFloat) -> CGSize {
        let maxX = max(0, (image.size.width * baseScale * zoom - side) / 2)
        let maxY = max(0, (image.size.height * baseScale * zoom - side) / 2)
        return CGSize(width: min(maxX, max(-maxX, proposed.width)),
                      height: min(maxY, max(-maxY, proposed.height)))
    }

    /// The part of the photo under the crop box, as a square image.
    private func cropped(side: CGFloat, baseScale: CGFloat) -> UIImage {
        let scale = baseScale * zoom                       // screen points per image point
        let cropSideInImage = side / scale
        let originX = (image.size.width * scale / 2 - offset.width - side / 2) / scale
        let originY = (image.size.height * scale / 2 - offset.height - side / 2) / scale

        let out = min(outputSize, cropSideInImage)
        let k = out / cropSideInImage
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: format).image { _ in
            image.draw(in: CGRect(x: -originX * k, y: -originY * k,
                                  width: image.size.width * k, height: image.size.height * k))
        }
    }
}

/// Dims everything outside the crop box and outlines it.
private struct CropMask: View {
    let side: CGFloat
    let shape: CropShape

    var body: some View {
        GeometryReader { geo in
            let box = CGRect(x: (geo.size.width - side) / 2, y: (geo.size.height - side) / 2,
                             width: side, height: side)
            ZStack {
                Path { p in
                    p.addRect(CGRect(origin: .zero, size: geo.size))
                    if shape == .circle { p.addEllipse(in: box) } else { p.addRect(box) }
                }
                .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))

                Group {
                    if shape == .circle {
                        Circle().stroke(Color.sonexMilk, lineWidth: 2)
                    } else {
                        Rectangle().stroke(Color.sonexMilk, lineWidth: 2)
                    }
                }
                .frame(width: side, height: side)
                .position(x: box.midX, y: box.midY)
            }
        }
        .ignoresSafeArea()
    }
}
