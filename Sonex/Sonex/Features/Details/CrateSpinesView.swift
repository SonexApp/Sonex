//
//  CrateSpinesView.swift
//  Sonex
//
//  SNX-101 (redesigned Dec 9, owner reference): the crate's records stand in
//  a row as tall, slim 3D sleeves (`Vinyl3DView`), resting almost spine-on.
//  Each spine is a solid color taken from the cover's edge, with small
//  artist + album lettering. Drag to scroll; the row wraps around, so it
//  scrolls without end. SNX-101c: tilting the phone left turns every record
//  toward its front cover, tilting right toward its back (photo or the
//  generated back), only as far as it can go without overlapping its
//  neighbours; forward / back leans the row. Tap a record to open
//  Album Details. With Reduce Motion, or without a motion sensor, the row
//  holds still.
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

    /// How far the records are turned when the phone is held as it was when
    /// the view opened: almost spine-on (owner, Dec 9).
    private static let restingAngle: Double = 88
    /// Spine thickness as a share of the slab's height.
    private static let spineShare: CGFloat = 0.058
    /// Phone tilt (degrees) that turns the records as far as they can go.
    private static let fullTilt: Double = 30
    /// Perspective of each record (shared with the overlap limit). Gentle,
    /// so the spine nearest the camera isn't blown up.
    private static let perspective: CGFloat = 0.25
    /// How much bigger than `slab` the nearest face gets at this perspective
    /// (room the row reserves so records don't run into the caption).
    private static let nearGrowth: CGFloat = 1.18

    private var usesTilt: Bool { !reduceMotion && tilt.isAvailable }

    private var count: Int { entries.count }

    /// The record nearest the centre (wrapped into range).
    private var centredIndex: Int { wrap(Int(position.rounded())) }
    private var centred: VinylEntry? { entries.isEmpty ? nil : entries[centredIndex] }

    var body: some View {
        GeometryReader { geo in
            let slab = max(140, min(geo.size.width * 0.9, geo.size.height * 0.56, 420))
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
        .task(id: images.count) { spineColors = VinylSpineColor.colors(for: entries, images: images) }
    }

    // MARK: - Row

    private func row(width: CGFloat, slab: CGFloat) -> some View {
        let spine = slab * Self.spineShare
        let spacing = slab * 0.24
        let reach = Int((width / 2) / spacing) + 3
        let base = Int(position.rounded())
        // Tilt turns the row: left / right turns every record toward its
        // front or its back, forward / back leans the row (owner: "tilt 360").
        // Records only turn as far as they can without reaching a neighbour:
        // the limit is where a record's on-screen width (plus the centred
        // record's 4% zoom and a small gap) fills the space between centres.
        let range = VinylBox.turnRange(around: Self.restingAngle,
                                       maxWidth: (spacing - max(4, spacing * 0.08)) / 1.02,
                                       side: slab, spine: spine, perspective: Self.perspective)
        let unit = usesTilt ? min(max(tilt.roll / Self.fullTilt, -1), 1) : 0
        let turn = unit >= 0
            ? Self.restingAngle - unit * (Self.restingAngle - range.lowerBound)   // toward the front
            : Self.restingAngle - unit * (range.upperBound - Self.restingAngle)   // toward the back
        let lean = usesTilt ? tilt.pitch * 0.25 : 0

        return ZStack {
            if count > 0 {
                // Slots are absolute positions on the endless row; each shows
                // record `slot mod count`, so short crates repeat around.
                ForEach((base - reach)...(base + reach), id: \.self) { slot in
                    let vinyl = entries[wrap(slot)]
                    let offset = CGFloat(slot) - position
                    let isCentre = slot == base
                    Vinyl3DView(vinyl: vinyl, angle: turn, side: slab, spine: spine,
                                spineColor: spineColors[vinyl.id] ?? VinylSpineColor.palette(for: vinyl.id),
                                stickers: CoverStickers(vinyl: vinyl, isWishlisted: isWishlistCrate, size: 26),
                                perspective: Self.perspective)
                        .shadow(color: .black.opacity(0.45), radius: 10, x: 6, y: 8)
                    .rotation3DEffect(.degrees(lean), axis: (x: 1, y: 0, z: 0), perspective: 0.2)
                        .scaleEffect(isCentre ? 1.04 : 1)
                        .offset(x: offset * spacing)
                        // A turned face recedes behind its neighbour: fronts
                        // reach right, backs reach left.
                        .zIndex(turn <= 90 ? Double(slot) : -Double(slot))
                        .onTapGesture { onOpen(vinyl) }
                }
            }
        }
        .frame(width: width, height: slab * Self.nearGrowth * 1.04)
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

// MARK: - Tilt

/// SNX-101: how far the phone is tilted from the way it was held when the
/// view opened, in degrees, smoothed. `roll` (left / right) turns the row
/// toward the fronts or the backs; `pitch` (forward / back) leans it.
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
        // Low-pass, then clamp to ±45° (the view maps ~35° to a full front
        // or back).
        smoothed.roll += (r - base.roll - smoothed.roll) * 0.18
        smoothed.pitch += (p - base.pitch - smoothed.pitch) * 0.18
        let newRoll = min(max(smoothed.roll, -45), 45)
        let newPitch = min(max(smoothed.pitch, -30), 30)
        if abs(newRoll - roll) > 0.4 { roll = newRoll }
        if abs(newPitch - pitch) > 0.4 { pitch = newPitch }
    }
}
