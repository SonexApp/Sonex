//
//  GeneratedSleeveArt.swift
//  Sonex
//
//  SNX-100: a retro record sleeve drawn from the record itself, for records
//  with no cover photo. Everything (layout, colours, grain, wear) comes from
//  `SleeveDesign`, so a record always gets the same sleeve. Sizes are
//  fractions of the side, so it reads the same at 1200 px and as a thumbnail.
//

import SwiftUI
import SonexShared

struct GeneratedSleeveArt: View {
    let title: String
    let artist: String
    let design: SleeveDesign

    init(title: String, artist: String, recordId: String) {
        self.title = title
        self.artist = artist
        self.design = SleeveDesign(title: title, artist: artist, recordId: recordId)
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let scheme = Scheme.all[design.pick(Scheme.all.count, salt: 1)]
            ZStack {
                scheme.paper
                artwork(side: side, scheme: scheme)
                grain(side: side, scheme: scheme)
                wear(side: side)
            }
            .frame(width: side, height: side)
            .clipped()
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Generated cover for \(title) by \(artist)")
        .accessibilityAddTraits(.isImage)
    }

    // MARK: Colours

    /// Brand-palette combinations. `primary` and `ink` both read on `paper`
    /// (≥ 4.5:1), so type is always set in one of them over paper.
    private struct Scheme {
        let paper: Color, primary: Color, secondary: Color, ink: Color

        static let all: [Scheme] = [
            Scheme(paper: .sonexMilk, primary: .sonexSpicy, secondary: .sonexOlive, ink: .sonexEspresso),
            Scheme(paper: .sonexWine, primary: .sonexNeon, secondary: .sonexSpicy, ink: .sonexMilk),
            Scheme(paper: .sonexEspresso, primary: .sonexNeon, secondary: .sonexSpicy, ink: .sonexMilk),
            Scheme(paper: .sonexOlive, primary: .sonexMilk, secondary: .sonexWine, ink: .sonexMilk),
            Scheme(paper: .sonexSpicy, primary: .sonexMilk, secondary: .sonexEspresso, ink: .sonexMilk),
            Scheme(paper: .sonexNeon, primary: .sonexWine, secondary: .sonexOlive, ink: .sonexEspresso),
        ]
    }

    // MARK: Type

    private var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty ? "Untitled" : trimmed).uppercased()
    }

    private var displayArtist: String {
        artist.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func titleText(_ size: CGFloat, color: Color, lines: Int = 2) -> some View {
        Text(displayTitle)
            .font(.system(size: size, weight: .black).width(.condensed))
            .foregroundStyle(color)
            .lineLimit(lines)
            .minimumScaleFactor(0.35)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func artistText(_ size: CGFloat, color: Color) -> some View {
        Text(displayArtist)
            .font(.system(size: size, weight: .bold, design: .monospaced))
            .tracking(size * 0.12)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Layouts

    @ViewBuilder
    private func artwork(side s: CGFloat, scheme: Scheme) -> some View {
        switch design.style {
        case .rings: rings(s, scheme)
        case .stripes: stripes(s, scheme)
        case .bigType: bigType(s, scheme)
        case .halftone: halftone(s, scheme)
        case .splitBlock: splitBlock(s, scheme)
        }
    }

    /// Concentric rings around an off-centre label, title on a band below.
    private func rings(_ s: CGFloat, _ c: Scheme) -> some View {
        let center = CGPoint(x: s * (0.3 + 0.4 * design.unit(10)), y: s * (0.26 + 0.18 * design.unit(11)))
        let count = 6 + design.pick(5, salt: 12)
        let colors = [c.primary, c.secondary, c.paper]
        return ZStack(alignment: .bottom) {
            Canvas { context, _ in
                for i in (0..<count).reversed() {
                    let r = s * (0.07 + 0.075 * CGFloat(i))
                    let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(colors[i % colors.count]))
                }
                let hole = s * 0.012
                context.fill(Path(ellipseIn: CGRect(x: center.x - hole, y: center.y - hole, width: hole * 2, height: hole * 2)),
                             with: .color(c.ink))
            }
            VStack(alignment: .leading, spacing: s * 0.015) {
                titleText(s * 0.1, color: c.ink)
                artistText(s * 0.04, color: c.ink)
            }
            .padding(.horizontal, s * 0.07)
            .padding(.vertical, s * 0.05)
            .frame(maxWidth: .infinity, minHeight: s * 0.3, alignment: .bottomLeading)
            .background(c.paper)
        }
    }

    /// Seventies bands across the middle, type above and below.
    private func stripes(_ s: CGFloat, _ c: Scheme) -> some View {
        let bands = 3 + design.pick(3, salt: 20)
        let top = s * (0.4 + 0.06 * design.unit(21))
        let bandHeight = s * 0.3 / CGFloat(bands)
        let colors = [c.primary, c.secondary, c.ink]
        let rise = s * 0.12 * (design.unit(22) - 0.5) // gentle slant
        return ZStack {
            Canvas { context, _ in
                for i in 0..<bands {
                    let y = top + CGFloat(i) * bandHeight
                    var band = Path()
                    band.move(to: CGPoint(x: 0, y: y + rise))
                    band.addLine(to: CGPoint(x: s, y: y - rise))
                    band.addLine(to: CGPoint(x: s, y: y - rise + bandHeight * 0.82))
                    band.addLine(to: CGPoint(x: 0, y: y + rise + bandHeight * 0.82))
                    band.closeSubpath()
                    context.fill(band, with: .color(colors[i % colors.count]))
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                titleText(s * 0.12, color: c.ink)
                    .frame(height: top - s * 0.1, alignment: .topLeading)
                Spacer(minLength: 0)
                artistText(s * 0.045, color: c.ink)
            }
            .padding(s * 0.07)
        }
    }

    /// The title is the artwork, with a big disc behind it.
    private func bigType(_ s: CGFloat, _ c: Scheme) -> some View {
        let r = s * (0.32 + 0.1 * design.unit(30))
        let center = CGPoint(x: s * (0.55 + 0.35 * design.unit(31)), y: s * (0.1 + 0.25 * design.unit(32)))
        return ZStack {
            Canvas { context, _ in
                context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                             with: .color(c.secondary.opacity(0.85)))
            }
            VStack(alignment: .leading, spacing: s * 0.025) {
                Spacer(minLength: 0)
                titleText(s * 0.22, color: c.primary, lines: 3)
                Rectangle().fill(c.ink).frame(height: max(1, s * 0.008))
                artistText(s * 0.045, color: c.ink)
            }
            .padding(s * 0.07)
        }
    }

    /// A halftone dot field fading from one corner, title boxed below.
    private func halftone(_ s: CGFloat, _ c: Scheme) -> some View {
        let grid = 26
        let step = s / CGFloat(grid)
        let focus = CGPoint(x: s * design.unit(40), y: s * 0.35 * design.unit(41))
        return ZStack(alignment: .bottomLeading) {
            Canvas { context, _ in
                let reach = s * 1.1
                for row in 0...grid {
                    for col in 0...grid {
                        let p = CGPoint(x: (CGFloat(col) + (row.isMultiple(of: 2) ? 0 : 0.5)) * step,
                                        y: CGFloat(row) * step)
                        let falloff = max(0, 1 - hypot(p.x - focus.x, p.y - focus.y) / reach)
                        let r = step * 0.5 * pow(falloff, 1.3)
                        guard r > step * 0.04 else { continue }
                        context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                                     with: .color(c.primary))
                    }
                }
            }
            VStack(alignment: .leading, spacing: s * 0.015) {
                Rectangle().fill(c.secondary).frame(width: s * 0.16, height: s * 0.02)
                titleText(s * 0.1, color: c.ink)
                artistText(s * 0.04, color: c.ink)
            }
            .padding(s * 0.05)
            .background(c.paper)
            .padding(s * 0.05)
        }
    }

    /// Two colour blocks with a sun sitting on the seam.
    private func splitBlock(_ s: CGFloat, _ c: Scheme) -> some View {
        let seam = s * (0.56 + 0.08 * design.unit(50))
        let sunX = s * (0.28 + 0.44 * design.unit(51))
        let sunR = s * 0.19
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                context.fill(Path(CGRect(x: 0, y: seam, width: s, height: s - seam)), with: .color(c.secondary))
                let sun = Path(ellipseIn: CGRect(x: sunX - sunR, y: seam - sunR, width: sunR * 2, height: sunR * 2))
                context.fill(sun, with: .color(c.primary))
                // Horizon lines cut through the lower half of the sun.
                for i in 1...4 {
                    let y = seam + sunR * CGFloat(i) * 0.2
                    context.fill(Path(CGRect(x: sunX - sunR, y: y, width: sunR * 2, height: sunR * 0.07)),
                                 with: .color(c.secondary))
                }
            }
            VStack(alignment: .leading, spacing: s * 0.015) {
                titleText(s * 0.1, color: c.ink)
                artistText(s * 0.04, color: c.ink)
            }
            .frame(height: seam - sunR - s * 0.08, alignment: .topLeading)
            .padding(s * 0.07)
        }
    }

    // MARK: Finish

    /// Fine print grain: tiny light and dark specks.
    private func grain(side s: CGFloat, scheme: Scheme) -> some View {
        let count = min(5000, Int(s * s / 280))
        let speck = max(0.5, s * 0.0022)
        return Canvas { context, _ in
            var state = design.seed | 1
            func next() -> CGFloat {
                // xorshift64*: cheap and stable for thousands of specks.
                state ^= state >> 12; state ^= state << 25; state ^= state >> 27
                return CGFloat((state &* 0x2545_F491_4F6C_DD1D) >> 11) / CGFloat(UInt64(1) << 53)
            }
            for i in 0..<count {
                let rect = CGRect(x: next() * s, y: next() * s, width: speck, height: speck)
                let tone: Color = i.isMultiple(of: 2) ? .sonexMilk : .sonexEspresso
                context.fill(Path(ellipseIn: rect), with: .color(tone.opacity(0.05 + 0.08 * next())))
            }
        }
        .allowsHitTesting(false)
    }

    /// Ring wear, scuffed edges and softened corners.
    private func wear(side s: CGFloat) -> some View {
        Canvas { context, _ in
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: s * 0.008))
                let r = s * 0.43
                let ring = Path(ellipseIn: CGRect(x: s / 2 - r, y: s / 2 - r, width: r * 2, height: r * 2))
                layer.stroke(ring, with: .color(.sonexMilk.opacity(0.07)), lineWidth: s * 0.03)
                layer.stroke(Path(CGRect(x: 0, y: 0, width: s, height: s)),
                             with: .color(.sonexMilk.opacity(0.3)), lineWidth: s * 0.014)
                let corners = [CGPoint(x: 0, y: 0), CGPoint(x: s, y: 0), CGPoint(x: 0, y: s), CGPoint(x: s, y: s)]
                for (index, corner) in corners.enumerated() {
                    let size = s * (0.03 + 0.04 * design.unit(UInt64(60 + index)))
                    layer.fill(Path(ellipseIn: CGRect(x: corner.x - size / 2, y: corner.y - size / 2, width: size, height: size)),
                               with: .color(.sonexMilk.opacity(0.35)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

#Preview {
    ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))]) {
            ForEach(0..<12, id: \.self) { i in
                GeneratedSleeveArt(title: ["Blue Lines", "Discovery", "Midnight Marauders", "Aja"][i % 4],
                                   artist: ["Massive Attack", "Daft Punk", "A Tribe Called Quest", "Steely Dan"][i % 4],
                                   recordId: "preview-\(i)")
            }
        }
        .padding()
    }
}
