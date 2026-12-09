//
//  SleeveView.swift
//  Sonex
//
//  VIS-33: an album cover drawn as a real sleeve: the cover face with a few
//  points of cardboard edge on the right and bottom, a soft shadow, and an
//  optional perspective tilt. Everything is vector drawing (no per-frame
//  image work), so whole crates of sleeves stay smooth.
//  Used by the crate Stack and Scatter views and the Spines view (SNX-101).
//

import SwiftUI

struct SleeveView<Face: View>: View {
    /// Thickness of the visible edge, in points.
    var depth: CGFloat = 5
    /// Edge color; defaults to a neutral cardboard tone.
    var edge: Color = SleeveEdge.cardboard
    /// Shadow blur; 0 draws no shadow (cheaper for sleeves deep in a pile).
    var shadowRadius: CGFloat = 10
    /// Perspective tilt in degrees: `x` leans the top toward / away from the
    /// viewer, `y` turns the sleeve left / right.
    var tilt: (x: Double, y: Double) = (0, 0)
    @ViewBuilder let face: () -> Face

    var body: some View {
        ZStack(alignment: .topLeading) {
            SleeveEdge(depth: depth)
                .fill(LinearGradient(colors: [edge, edge.mix(with: .black, by: 0.35)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            face()
                .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
        }
        .compositingGroup()
        .shadow(color: .black.opacity(shadowRadius > 0 ? 0.4 : 0),
                radius: shadowRadius, x: depth / 2, y: depth + shadowRadius / 3)
        .rotation3DEffect(.degrees(tilt.x), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
        .rotation3DEffect(.degrees(tilt.y), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
    }
}

/// The right and bottom sides of a sleeve, extruded `depth` points down and
/// right of the face. Drawn behind the face, so only the sides show.
struct SleeveEdge: Shape {
    static let cardboard = Color(red: 0.62, green: 0.52, blue: 0.40)

    var depth: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.maxX, y: rect.minY + 1))
            p.addLine(to: CGPoint(x: rect.maxX + depth, y: rect.minY + depth))
            p.addLine(to: CGPoint(x: rect.maxX + depth, y: rect.maxY + depth))
            p.addLine(to: CGPoint(x: rect.minX + depth, y: rect.maxY + depth))
            p.addLine(to: CGPoint(x: rect.minX + 1, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}
