//
//  PaintedCrateView.swift
//  Sonex
//
//  VIS-16 (owner, Nov 24, style C): the Crates tab shows real stacked record
//  crates, not cards. Painted Wine slats with darker gaps and corner posts, a
//  faint worn-paint texture, a thin bare-wood rim, a dark handle cut-out, and
//  the crate name stenciled in cream with the record count under it. The
//  first few sleeves peek out over the rim.
//
//  The stencil look uses the system font (heavy, compressed, wide tracking):
//  no stencil font is bundled yet, and web fonts aren't allowed. Cream
//  (#F6E3CB) on Wine (#5C0A05) is about 13:1.
//

import SwiftUI
import SonexShared

struct PaintedCrateView: View {
    let name: String
    let recordCount: Int
    /// Up to 4 cover URLs for the sleeves peeking over the rim.
    var coverURLs: [String] = []

    private static let wine = Color(red: 0x5C / 255, green: 0x0A / 255, blue: 0x05 / 255)
    private static let wineDark = Color(red: 0x4F / 255, green: 0x08 / 255, blue: 0x03 / 255)
    private static let gap = Color(red: 0x22 / 255, green: 0x04 / 255, blue: 0x02 / 255)
    private static let bareWood = Color(red: 0x9A / 255, green: 0x6A / 255, blue: 0x42 / 255)

    var body: some View {
        VStack(spacing: 0) {
            sleeves
                .frame(height: 34)
                .padding(.horizontal, 14)
                .zIndex(0)
            crateBody
                .frame(height: 96)
                .zIndex(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(recordCount) record\(recordCount == 1 ? "" : "s")")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Sleeves over the rim

    private var sleeves: some View {
        GeometryReader { geo in
            let count = max(min(coverURLs.isEmpty ? min(recordCount, 4) : coverURLs.count, 4), 0)
            let width = geo.size.width / 4.4
            HStack(alignment: .bottom, spacing: -width * 0.25) {
                ForEach(0..<count, id: \.self) { i in
                    sleeve(at: i)
                        .frame(width: width, height: width)
                        .rotationEffect(.degrees(Double((i * 7) % 9) - 4))
                        .offset(y: CGFloat((i * 5) % 7))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .offset(y: width * 0.55)
        }
    }

    @ViewBuilder
    private func sleeve(at index: Int) -> some View {
        if index < coverURLs.count {
            CachedAsyncImageView(url: coverURLs[index]) {
                Rectangle().fill(Color.sonexSurfaceElevated)
            }
            .scaledToFill()
            .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        } else {
            RoundedRectangle(cornerRadius: CoverStyle.cornerRadius)
                .fill([Color.sonexOlive, .sonexSpicy, .sonexMilk.opacity(0.8), .sonexNeon.opacity(0.7)][index % 4])
                .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        }
    }

    // MARK: Crate

    private var crateBody: some View {
        ZStack {
            // Slats with dark gaps
            VStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { row in
                    Rectangle().fill(row == 1 ? Self.wine : Self.wineDark)
                }
            }
            .background(Self.gap)

            // Worn paint: a few soft, lighter scuffs (stable, not random).
            Canvas { context, size in
                let scuffs: [(CGFloat, CGFloat, CGFloat)] = [(0.08, 0.2, 0.14), (0.7, 0.75, 0.2), (0.45, 0.1, 0.1), (0.9, 0.35, 0.08), (0.25, 0.85, 0.12)]
                context.addFilter(.blur(radius: 4))
                for (x, y, w) in scuffs {
                    let rect = CGRect(x: x * size.width, y: y * size.height, width: w * size.width, height: 5)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Self.bareWood.opacity(0.25)))
                }
            }
            .allowsHitTesting(false)

            // Corner posts
            HStack {
                post
                Spacer()
                post
            }

            // Bare-wood rim along the top edge
            VStack {
                Rectangle().fill(Self.bareWood).frame(height: 3)
                Spacer()
            }

            // Handle cut-out
            VStack {
                Capsule()
                    .fill(Color.black.opacity(0.85))
                    .frame(width: 46, height: 11)
                    .padding(.top, 10)
                Spacer()
            }

            // Stencil label
            VStack(spacing: 1) {
                Text(name.uppercased())
                    .font(.system(size: 17, weight: .black).width(.compressed))
                    .tracking(2.2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("\(recordCount) RECORD\(recordCount == 1 ? "" : "S")")
                    .font(.system(size: 10, weight: .heavy).width(.compressed))
                    .tracking(1.5)
                    .opacity(0.85)
            }
            .foregroundStyle(Color.sonexMilk)
            .padding(.horizontal, 18)
            .padding(.top, 18)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(color: .black.opacity(0.55), radius: 8, y: 6)
    }

    private var post: some View {
        Rectangle()
            .fill(LinearGradient(colors: [Self.gap, Self.wineDark], startPoint: .leading, endPoint: .trailing))
            .frame(width: 8)
    }
}

/// The crate dips slightly while pressed (VIS-16).
struct CratePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .offset(y: configuration.isPressed ? 3 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
