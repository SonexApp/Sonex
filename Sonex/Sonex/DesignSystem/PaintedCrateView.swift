//
//  PaintedCrateView.swift
//  Sonex
//
//  VIS-16 (owner, Nov 24, style C): the Crates tab shows real stacked record
//  crates, not cards. Painted Wine slats with darker gaps and corner posts, a
//  faint worn-paint texture, a thin bare-wood rim, a dark handle cut-out, and
//  the crate name stenciled in cream with the record count under it.
//  VIS-22: up to 4 full-width covers stand in it as a slightly skewed stack.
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
    /// Up to 4 cover URLs, front cover first.
    var coverURLs: [String] = []

    private static let wine = Color(red: 0x5C / 255, green: 0x0A / 255, blue: 0x05 / 255)
    private static let wineDark = Color(red: 0x4F / 255, green: 0x08 / 255, blue: 0x03 / 255)
    private static let gap = Color(red: 0x22 / 255, green: 0x04 / 255, blue: 0x02 / 255)
    private static let bareWood = Color(red: 0x9A / 255, green: 0x6A / 255, blue: 0x42 / 255)

    // VIS-22 (owner, Dec 1): the covers are the full width of the crate and
    // stand in it as a slightly skewed stack, so the front cover and the tops
    // of the next few show above the rim, like flipping through a real crate.
    // Every size is a fraction of the crate's width so it scales with the grid.
    private static let maxCovers = 4
    private static let topPad: CGFloat = 0.05      // room for the tilted back cover
    private static let step: CGFloat = 0.09        // how much each cover behind peeks up
    private static let frontPeek: CGFloat = 0.40   // front cover showing above the rim
    private static let bodyHeight: CGFloat = 0.56  // the crate itself
    /// Height ÷ width of the whole view.
    static let heightRatio = topPad + CGFloat(maxCovers - 1) * step + frontPeek + bodyHeight

    /// Small fixed tilts and side shifts (front first), so the stack looks hand-filed but never jumps.
    private static let tilts: [Double] = [0, -3.5, 2.8, -1.8]
    private static let shifts: [CGFloat] = [0, -0.035, 0.04, -0.02]

    private var coverCount: Int {
        min(coverURLs.isEmpty ? recordCount : coverURLs.count, Self.maxCovers)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let coverWidth = w * 0.86
            let frontTop = w * (Self.topPad + CGFloat(Self.maxCovers - 1) * Self.step)
            let rim = frontTop + w * Self.frontPeek
            ZStack(alignment: .top) {
                // Back to front, so the front cover is drawn last.
                ForEach(Array((0..<coverCount).reversed()), id: \.self) { i in
                    sleeve(at: i)
                        .frame(width: coverWidth, height: coverWidth)
                        .shadow(color: .black.opacity(0.55), radius: 4, y: 2)
                        .rotationEffect(.degrees(Self.tilts[i]), anchor: .bottom)
                        .offset(x: w * Self.shifts[i], y: frontTop - w * Self.step * CGFloat(i))
                }
                if coverCount == 0 {
                    Text("Empty")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk.opacity(0.35))
                        .offset(y: rim - 22)
                }
                crateBody
                    .frame(width: w, height: w * Self.bodyHeight)
                    .offset(y: rim)
            }
            // The covers end above the crate's bottom edge, so the crate hides them.
            .frame(width: w, height: w * Self.heightRatio, alignment: .top)
        }
        .aspectRatio(1 / Self.heightRatio, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(recordCount) record\(recordCount == 1 ? "" : "s")")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private func sleeve(at index: Int) -> some View {
        if index < coverURLs.count {
            CachedAsyncImageView(url: coverURLs[index]) {
                Rectangle().fill(Color.sonexSurfaceElevated)
            }
            .scaledToFill()
            .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
        } else {
            // Covers still loading (or offline without a cache): plain sleeves.
            RoundedRectangle(cornerRadius: CoverStyle.cornerRadius)
                .fill([Color.sonexOlive, .sonexSpicy, .sonexMilk.opacity(0.8), .sonexNeon.opacity(0.7)][index % 4])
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
