//
//  SpinningVinylView.swift
//  Sonex
//
//  SNX-102b (owner, Dec 9): the Album Details record turns slowly on its
//  own. Dragging takes hold of it, letting go throws it with the drag's
//  speed, and it eases back to the slow spin in the direction it was last
//  pushed. The angle is stepped every frame (TimelineView), never animated
//  with withAnimation: `Vinyl3DView` draws one angle at a time, so an
//  animated jump would swap faces instead of turning.
//
//  Reduce Motion: no ambient spin or momentum; dragging still turns it and
//  letting go settles on the nearest face.
//

import SwiftUI
import SonexShared

/// The record's motion. Angle and speed change every frame without
/// triggering SwiftUI updates; `revision` is observed for the changes that
/// need a redraw while no frames are running (Reduce Motion).
@Observable
final class VinylSpin {
    /// Slow turn when nobody is touching it, degrees per second.
    static let ambientSpeed: Double = 14
    /// Fastest a push can spin it.
    static let maxSpeed: Double = 900
    /// How quickly a push fades back to the ambient turn (per second).
    static let settleRate: Double = 1.1
    /// Degrees of turn per point of drag.
    static let dragGain: Double = 0.6

    @ObservationIgnored private(set) var angle: Double = -18
    @ObservationIgnored private var speed: Double = ambientSpeed
    @ObservationIgnored private var direction: Double = 1
    @ObservationIgnored private var lastStep: Date?
    @ObservationIgnored private var dragOrigin: Double?
    private(set) var revision = 0

    var isDragging: Bool { dragOrigin != nil }

    /// The back is facing the viewer.
    var showsBack: Bool { cos(angle * .pi / 180) < 0 }

    /// Advances the free spin to `date`. Called once per frame.
    func step(to date: Date, ambient: Bool) -> Double {
        defer { lastStep = date }
        guard let last = lastStep, dragOrigin == nil else { return angle }
        let dt = min(max(date.timeIntervalSince(last), 0), 1 / 20)
        let target = ambient ? direction * Self.ambientSpeed : 0
        speed += (target - speed) * (1 - exp(-dt * Self.settleRate))
        angle += speed * dt
        return angle
    }

    func dragChanged(translation: CGFloat) {
        let origin = dragOrigin ?? angle
        dragOrigin = origin
        angle = origin + Double(translation) * Self.dragGain
        revision &+= 1
    }

    /// Throws the record with the finger's speed (points per second).
    func dragEnded(velocity: CGFloat, momentum: Bool) {
        dragOrigin = nil
        lastStep = nil
        if momentum {
            let thrown = Double(velocity) * Self.dragGain
            speed = min(max(thrown, -Self.maxSpeed), Self.maxSpeed)
            if abs(thrown) > 30 { direction = thrown < 0 ? -1 : 1 }
        } else {
            speed = 0
            angle = (angle / 180).rounded() * 180
        }
        revision &+= 1
    }

    /// Turns to the front or back (after a new photo, or from VoiceOver).
    func show(back: Bool) {
        let offset: Double = back ? 180 : 0
        angle = ((angle - offset) / 360).rounded() * 360 + offset
        speed = 0
        lastStep = nil
        revision &+= 1
    }
}

struct SpinningVinylView: View {
    let vinyl: VinylEntry
    let spin: VinylSpin
    let side: CGFloat
    let spineColor: Color
    var stickers: CoverStickers? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let _ = spin.revision   // redraw on drag / show while frames are paused
        let paused = (reduceMotion && !spin.isDragging) || scenePhase != .active
        TimelineView(.animation(paused: paused)) { context in
            let angle = spin.step(to: context.date, ambient: !reduceMotion)
            Vinyl3DView(vinyl: vinyl, angle: angle, side: side, spine: side * 0.04,
                        spineColor: spineColor, stickers: stickers,
                        stickerInset: 12, perspective: 0.3)
        }
        .frame(width: side, height: side)
        .shadow(color: .black.opacity(0.5), radius: 18, x: 0, y: 14)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { spin.dragChanged(translation: $0.translation.width) }
                .onEnded { spin.dragEnded(velocity: $0.velocity.width, momentum: !reduceMotion) }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cover of \(vinyl.title) by \(vinyl.artist), turning")
        .accessibilityHint("Drag sideways to spin the record.")
        .accessibilityAction(named: "Show front cover") { spin.show(back: false) }
        .accessibilityAction(named: "Show back cover") { spin.show(back: true) }
    }
}
