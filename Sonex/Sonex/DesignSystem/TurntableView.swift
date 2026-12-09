//
//  TurntableView.swift
//  Sonex
//
//  VIS-17b (design T5, owner Nov 24): a turntable on the painted-Wine plinth
//  used for the crates (VIS-16). Only the record turns, slowly (about 7 s a
//  turn), under a still sheen so the spin reads as real. Silver tonearm
//  resting on the record; two knobs, one Neon. Decorative: hidden from
//  VoiceOver. Stops for Reduce Motion, when its tab isn't showing, or when
//  the app is in the background.
//

import SwiftUI

struct TurntableView: View {
    /// False shows the record still.
    var isSpinning = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private static let wine = Color(red: 0x5C / 255, green: 0x0A / 255, blue: 0x05 / 255)
    private static let bareWood = Color(red: 0x9A / 255, green: 0x6A / 255, blue: 0x42 / 255)
    private static let secondsPerTurn = 7.0
    /// Height ÷ width. VIS-28 (owner, Dec 2): a wide, short deck (was 0.86),
    /// which leaves the room to Recently added.
    private static let heightRatio: CGFloat = 0.5

    private var running: Bool { isSpinning && !reduceMotion && scenePhase == .active }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = w * Self.heightRatio
            let platter = h * 0.90
            ZStack(alignment: .topLeading) {
                plinth
                // Platter mat + record
                ZStack {
                    Circle().fill(Color(white: 0.08))
                        .frame(width: platter, height: platter)
                        .shadow(color: .black.opacity(0.7), radius: 3, x: 0, y: 1)
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !running)) { timeline in
                        let t = running ? timeline.date.timeIntervalSinceReferenceDate : 0
                        let angle = (t / Self.secondsPerTurn).truncatingRemainder(dividingBy: 1) * 360
                        record(size: platter * 0.94)
                            .rotationEffect(.degrees(angle))
                    }
                    // Still sheen on top, so the spin reads.
                    Circle()
                        .fill(AngularGradient(colors: [.clear, .white.opacity(0.10), .clear, .clear, .white.opacity(0.06), .clear],
                                              center: .center))
                        .frame(width: platter * 0.94, height: platter * 0.94)
                        .allowsHitTesting(false)
                }
                .frame(width: platter, height: platter)
                .position(x: w * 0.38, y: h * 0.5)

                tonearm(width: w, height: h)
                knobs(width: w, height: h)
            }
            .frame(width: w, height: h)
        }
        .aspectRatio(1 / Self.heightRatio, contentMode: .fit)
        .accessibilityHidden(true)
    }

    // MARK: Parts

    private var plinth: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(Self.wine)
            .overlay(alignment: .top) {
                Rectangle().fill(Self.bareWood).frame(height: 3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: [.white.opacity(0.06), .clear, .black.opacity(0.25)],
                                         startPoint: .top, endPoint: .bottom))
            )
            .shadow(color: .black.opacity(0.6), radius: 14, y: 8)
    }

    private func record(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(white: 0.04))
            // Grooves
            ForEach(0..<14, id: \.self) { i in
                Circle()
                    .stroke(Color.white.opacity(i % 3 == 0 ? 0.07 : 0.035), lineWidth: 0.6)
                    .frame(width: size * (0.42 + CGFloat(i) * 0.04), height: size * (0.42 + CGFloat(i) * 0.04))
            }
            // Label: cream with a Spicy ring
            Circle().fill(Color.sonexSpicy).frame(width: size * 0.36, height: size * 0.36)
            Circle().fill(Color.sonexMilk).frame(width: size * 0.31, height: size * 0.31)
            VStack(spacing: 1) {
                Text("SONEX").font(.system(size: size * 0.045, weight: .black)).tracking(1)
                Text("33⅓ RPM").font(.system(size: size * 0.028, weight: .semibold))
            }
            .foregroundStyle(Color.sonexWine)
            Circle().fill(Color.black).frame(width: size * 0.025, height: size * 0.025)
        }
        .frame(width: size, height: size)
    }

    private func tonearm(width w: CGFloat, height h: CGFloat) -> some View {
        let pivot = CGPoint(x: w * 0.79, y: h * 0.20)
        let needle = CGPoint(x: w * 0.53, y: h * 0.74)
        return ZStack {
            // Arm: from the pivot down onto the record's outer grooves.
            Path { p in
                p.move(to: pivot)
                p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.60))
                p.addLine(to: needle)
            }
            .stroke(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.6)], startPoint: .top, endPoint: .bottom),
                    style: StrokeStyle(lineWidth: h * 0.032, lineCap: .round, lineJoin: .round))
            .shadow(color: .black.opacity(0.6), radius: 3, x: 2, y: 3)
            // Headshell
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(white: 0.75))
                .frame(width: h * 0.11, height: h * 0.06)
                .rotationEffect(.degrees(-18))
                .position(needle)
            // Pivot
            Circle().fill(Color(white: 0.8)).frame(width: h * 0.15, height: h * 0.15)
                .overlay(Circle().fill(Color(white: 0.45)).frame(width: h * 0.065))
                .position(pivot)
        }
    }

    private func knobs(width w: CGFloat, height h: CGFloat) -> some View {
        HStack(spacing: w * 0.03) {
            Circle().fill(Color(white: 0.75)).frame(width: h * 0.11)
            Circle().fill(Color.sonexNeon).frame(width: h * 0.11)
        }
        .position(x: w * 0.87, y: h * 0.82)
    }
}
