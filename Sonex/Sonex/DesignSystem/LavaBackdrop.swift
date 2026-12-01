//
//  LavaBackdrop.swift
//  Sonex
//
//  VIS-15 (owner, Nov 24): a black base with large, blurred brand-colored
//  shapes that drift slowly, a dark lava-lamp feel. Replaces the SNX-74
//  Espresso / Wine gradient.
//
//  Battery: one Canvas, redrawn at most 20 times a second, and only on the
//  selected tab, while the app is active and Reduce Motion is off (all five
//  tabs stay alive in TabContentRouter, so onAppear can't tell). Each blob
//  takes 30–60 s per loop. Sheets and pushed screens get the same look as a
//  still frame (`SonexBackdrop`). Known limit: a tab's backdrop keeps moving
//  under a half-height sheet opened from it.
//
//  Contrast: the blobs are dim (Neon is the faintest), so Milk body text
//  stays well above 4.5:1 everywhere.
//

import SwiftUI
import SonexShared

struct LavaBackdrop: View {
    /// False draws a single still frame (sub-screens, unselected tabs).
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// Brand blobs: color, opacity, size (fraction of the larger side),
    /// path center + radius (fractions), loop seconds, phase.
    private struct Blob {
        let color: Color
        let opacity: Double
        let size: CGFloat
        let center: CGPoint
        let orbit: CGSize
        let period: Double
        let phase: Double
    }

    private static let blobs: [Blob] = [
        Blob(color: .sonexWine,  opacity: 0.95, size: 0.85, center: CGPoint(x: 0.20, y: 0.18), orbit: CGSize(width: 0.18, height: 0.10), period: 52, phase: 0.0),
        Blob(color: .sonexSpicy, opacity: 0.55, size: 0.60, center: CGPoint(x: 0.85, y: 0.40), orbit: CGSize(width: 0.12, height: 0.16), period: 41, phase: 1.7),
        Blob(color: .sonexOlive, opacity: 0.80, size: 0.75, center: CGPoint(x: 0.30, y: 0.78), orbit: CGSize(width: 0.16, height: 0.12), period: 58, phase: 3.1),
        Blob(color: .sonexWine,  opacity: 0.70, size: 0.55, center: CGPoint(x: 0.75, y: 0.95), orbit: CGSize(width: 0.14, height: 0.08), period: 35, phase: 4.4),
        Blob(color: .sonexNeon,  opacity: 0.10, size: 0.45, center: CGPoint(x: 0.60, y: 0.62), orbit: CGSize(width: 0.20, height: 0.14), period: 47, phase: 2.2),
    ]

    private var isRunning: Bool { animated && !reduceMotion && scenePhase == .active }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isRunning)) { timeline in
            let t = isRunning ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas(opaque: true, rendersAsynchronously: true) { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                let side = max(size.width, size.height)
                context.addFilter(.blur(radius: side * 0.09))
                for blob in Self.blobs {
                    let angle = (t / blob.period) * 2 * .pi + blob.phase
                    let x = (blob.center.x + blob.orbit.width * cos(angle)) * size.width
                    let y = (blob.center.y + blob.orbit.height * sin(angle * 0.8)) * size.height
                    let d = side * blob.size * (1 + 0.06 * sin(angle * 1.3))
                    context.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)),
                                 with: .color(blob.color.opacity(blob.opacity * 0.55)))
                }
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The moving backdrop for a tab root: animates only while that tab is selected.
struct TabLavaBackdrop: View {
    let tab: SonexTab
    @Environment(TabRouter.self) private var router

    var body: some View {
        LavaBackdrop(animated: router.selectedTab == tab)
    }
}
