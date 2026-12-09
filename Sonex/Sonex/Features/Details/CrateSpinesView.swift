//
//  CrateSpinesView.swift
//  Sonex
//
//  SNX-101 (redesigned Dec 9, owner reference): the crate's records stand in
//  a row as tall, slim slabs, spine toward you, the cover face turned away.
//  Each spine is a solid color taken from the cover's edge, with small
//  artist + album lettering. Drag to scroll; the row wraps around, so it
//  scrolls without end. Tilting the phone (any direction) turns the whole
//  row to reveal more of the covers. Tap a record to open Album Details.
//  With Reduce Motion, or without a motion sensor, the row holds still.
//

import CoreMotion
import SwiftUI
import SonexShared

struct CrateSpinesView: View {
    let entries: [VinylEntry]
    /// Covers already loaded by the crate, keyed by URL (for spine colors).
    let images: [String: UIImage]
    let isWishlistCrate: Bool
    /// Shared with the other crate layouts (kept for the call site; slabs
    /// repeat in an endless row, so they don't take part in matched geometry).
    let coverSpace: Namespace.ID
    let onOpen: (VinylEntry) -> Void

    /// Row position in records (unbounded: the row wraps around).
    @State private var position: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var tilt = CollectionTiltMotion()
    @State private var spineColors: [String: Color] = [:]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far the slabs are turned from facing you when the phone is level:
    /// mostly spine, a sliver of cover.
    private static let restingAngle: Double = 64
    /// Spine thickness as a share of the slab's height.
    private static let spineShare: CGFloat = 0.058

    private var usesTilt: Bool { !reduceMotion && tilt.isAvailable }

    private var count: Int { entries.count }

    /// The record nearest the centre (wrapped into range).
    private var centredIndex: Int { wrap(Int(position.rounded())) }
    private var centred: VinylEntry? { entries.isEmpty ? nil : entries[centredIndex] }

    var body: some View {
        GeometryReader { geo in
            let slab = max(140, min(geo.size.width * 0.9, geo.size.height * 0.66, 460))
            VStack(spacing: 18) {
                Spacer(minLength: 0)
                row(width: geo.size.width, slab: slab)
                if let centred { caption(centred) }
                Spacer(minLength: 0)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear { updateTilt() }
        .onDisappear { tilt.stop() }
        .onChange(of: usesTilt) { updateTilt() }
        .sensoryFeedback(.selection, trigger: centredIndex)
        .task(id: images.count) { spineColors = SpineColor.colors(for: entries, images: images) }
    }

    // MARK: - Row

    private func row(width: CGFloat, slab: CGFloat) -> some View {
        let spine = slab * Self.spineShare
        let spacing = slab * 0.24
        let reach = Int((width / 2) / spacing) + 3
        let base = Int(position.rounded())
        // Tilt turns the row: left / right opens or closes the covers, forward
        // / back leans the row (owner: "tilt 360").
        let turn = Self.restingAngle - (usesTilt ? tilt.roll : 0)
        let lean = usesTilt ? tilt.pitch * 0.35 : 0

        return ZStack {
            if count > 0 {
                // Slots are absolute positions on the endless row; each shows
                // record `slot mod count`, so short crates repeat around.
                ForEach((base - reach)...(base + reach), id: \.self) { slot in
                    let vinyl = entries[wrap(slot)]
                    let offset = CGFloat(slot) - position
                    let isCentre = slot == base
                    RecordSlab(vinyl: vinyl,
                               spineColor: spineColors[vinyl.id] ?? SpineColor.palette(for: vinyl.id),
                               isWishlisted: isWishlistCrate,
                               side: slab, spine: spine, angle: turn)
                        .rotation3DEffect(.degrees(lean), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
                        .scaleEffect(isCentre ? 1.04 : 1)
                        .offset(x: offset * spacing - spine)
                        // Each slab's cover face recedes behind the next one.
                        .zIndex(Double(slot))
                        .onTapGesture { onOpen(vinyl) }
                }
            }
        }
        .frame(width: width, height: slab * 1.08)
        .contentShape(Rectangle())
        .animation(reduceMotion || dragStart != nil ? nil : .spring(response: 0.35, dampingFraction: 0.85),
                   value: base)
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    let start = dragStart ?? position
                    dragStart = start
                    position = start - value.translation.width / spacing
                }
                .onEnded { value in
                    let start = dragStart ?? position
                    dragStart = nil
                    let target = (start - value.predictedEndTranslation.width / spacing).rounded()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86)) {
                        position = target
                    }
                }
        )
        // VoiceOver: one adjustable element; swipe up / down to step, double-tap to open.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Records")
        .accessibilityValue(centred.map { "\($0.title) by \($0.artist), \(centredIndex + 1) of \(count)" } ?? "")
        .accessibilityHint("Swipe up or down to move through the records. Double-tap to open one.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let centred { onOpen(centred) } }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func caption(_ vinyl: VinylEntry) -> some View {
        VStack(spacing: 2) {
            Text(vinyl.title)
                .font(.headline)
                .foregroundStyle(Color.sonexMilk)
                .lineLimit(1)
            Text(vinyl.artist)
                .font(.subheadline)
                .foregroundStyle(Color.sonexAccent)
                .lineLimit(1)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .accessibilityHidden(true)     // the row's value says the same
    }

    // MARK: - Helpers

    private func wrap(_ index: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((index % count) + count) % count
    }

    private func step(_ delta: Int) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85)) {
            position = position.rounded() + CGFloat(delta)
        }
    }

    private func updateTilt() {
        if usesTilt { tilt.start() } else { tilt.stop() }
    }
}

// MARK: - Slab

/// One record as a thin box: the spine faces you (solid color, small
/// lettering) and the cover face turns away at `angle`. Square corners.
private struct RecordSlab: View {
    let vinyl: VinylEntry
    let spineColor: Color
    let isWishlisted: Bool
    let side: CGFloat
    let spine: CGFloat
    /// 0 = cover facing you, 90 = spine only.
    let angle: Double

    var body: some View {
        ZStack(alignment: .leading) {
            // Cover face, hinged on its left edge (where the spine meets it).
            cover
                .frame(width: side, height: side)
                .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0),
                                  anchor: .leading, perspective: 0.45)
            // Spine, hinged on its right edge, at a right angle to the cover.
            spineFace
                .frame(width: spine, height: side)
                .rotation3DEffect(.degrees(angle - 90), axis: (x: 0, y: 1, z: 0),
                                  anchor: .trailing, perspective: 0.45)
                .offset(x: -spine)
        }
        .frame(width: side, height: side, alignment: .leading)
        .offset(x: side / 2 - spine)        // centre on the spine, not the cover
        .shadow(color: .black.opacity(0.45), radius: 10, x: 6, y: 8)
        .accessibilityHidden(true)
    }

    private var cover: some View {
        CoverImage(url: vinyl.coverArtUrl) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                GeneratedSleeveArt(title: vinyl.title, artist: vinyl.artist, recordId: vinyl.id)
            }
        }
        .coverStickers(CoverStickers(vinyl: vinyl, isWishlisted: isWishlisted, size: 26), inset: 8)
        .clipShape(Rectangle())
        // Faces turned away from the light read a little darker.
        .overlay(Color.black.opacity(0.12 + angle / 90 * 0.25))
    }

    private var spineFace: some View {
        let ink = SpineColor.isLight(spineColor) ? Color.sonexEspresso : Color.sonexMilk
        return Rectangle()
            .fill(spineColor)
            .overlay(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.18)).frame(width: 1)   // catch-light on the edge
            }
            .overlay {
                // Reads top to bottom, like most record spines.
                HStack(spacing: 6) {
                    Text(vinyl.artist).fontWeight(.bold)
                    Text("·").opacity(0.6)
                    Text(vinyl.title)
                }
                .font(.system(size: max(7, min(9, spine * 0.36)), weight: .medium))
                .foregroundStyle(ink)
                .lineLimit(1)
                .frame(width: side - 24, height: spine, alignment: .center)
                .rotationEffect(.degrees(90))
            }
    }
}

// MARK: - Spine colors

/// Spines take a solid color from the cover's left edge (where a real
/// sleeve's spine meets its front), or a stable fallback tone.
private enum SpineColor {
    private static let cache = NSCache<NSString, UIColor>()
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    /// Dark, saturated tones that keep cream text readable.
    private static let tones: [Color] = [
        Color(red: 0.36, green: 0.04, blue: 0.02), Color(red: 0.13, green: 0.22, blue: 0.33),
        Color(red: 0.18, green: 0.29, blue: 0.20), Color(red: 0.40, green: 0.25, blue: 0.08),
        Color(red: 0.27, green: 0.16, blue: 0.33), Color(red: 0.15, green: 0.15, blue: 0.17),
        Color(red: 0.45, green: 0.18, blue: 0.13), Color(red: 0.08, green: 0.30, blue: 0.32)
    ]

    /// A stable color from the record's ID (FNV-1a; see BUG-20).
    static func palette(for id: String) -> Color {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in id.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return tones[Int(h % UInt64(tones.count))]
    }

    static func colors(for entries: [VinylEntry], images: [String: UIImage]) -> [String: Color] {
        var result: [String: Color] = [:]
        for vinyl in entries {
            guard let url = vinyl.coverArtUrl, let image = images[url],
                  let edge = edgeColor(of: image, key: url) else { continue }
            result[vinyl.id] = Color(uiColor: edge)
        }
        return result
    }

    /// Average of the leftmost 4% of the cover.
    private static func edgeColor(of image: UIImage, key: String) -> UIColor? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let input = CIImage(image: image) else { return nil }
        let e = input.extent
        let strip = CGRect(x: e.minX, y: e.minY, width: max(1, e.width * 0.04), height: e.height)
        guard let filter = CIFilter(name: "CIAreaAverage",
                                    parameters: [kCIInputImageKey: input,
                                                 kCIInputExtentKey: CIVector(cgRect: strip)]),
              let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let color = UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                            blue: CGFloat(pixel[2]) / 255, alpha: 1)
        cache.setObject(color, forKey: key as NSString)
        return color
    }

    /// Light spines get espresso text, dark ones cream.
    static func isLight(_ color: Color) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.45
    }
}

// MARK: - Tilt

/// SNX-101: how far the phone is tilted from the way it was held when the
/// view opened, in degrees, smoothed. `roll` (left / right) turns the row to
/// reveal the covers; `pitch` (forward / back) leans it.
@Observable
final class CollectionTiltMotion {
    private(set) var roll: Double = 0
    private(set) var pitch: Double = 0

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var baseline: (roll: Double, pitch: Double)?
    @ObservationIgnored private var smoothed: (roll: Double, pitch: Double) = (0, 0)

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        baseline = nil
        smoothed = (0, 0)
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let attitude = motion?.attitude else { return }
            MainActor.assumeIsolated {
                self?.update(roll: attitude.roll * 180 / .pi, pitch: attitude.pitch * 180 / .pi)
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        roll = 0
        pitch = 0
    }

    private func update(roll r: Double, pitch p: Double) {
        let base = baseline ?? (r, p)
        baseline = base
        // Low-pass, then clamp: up to 40° of turn reveals most of a cover;
        // the other way closes the row to spines only.
        smoothed.roll += (r - base.roll - smoothed.roll) * 0.18
        smoothed.pitch += (p - base.pitch - smoothed.pitch) * 0.18
        let newRoll = min(max(smoothed.roll * 1.4, -24), 40)
        let newPitch = min(max(smoothed.pitch, -30), 30)
        if abs(newRoll - roll) > 0.4 { roll = newRoll }
        if abs(newPitch - pitch) > 0.4 { pitch = newPitch }
    }
}
