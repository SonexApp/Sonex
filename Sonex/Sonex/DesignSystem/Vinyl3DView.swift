//
//  Vinyl3DView.swift
//  Sonex
//
//  SNX-101c / SNX-102b (owner, Dec 9): a record sleeve as a thin 3D box that
//  can turn all the way around: front cover, back cover and the two spines.
//  `angle` is the turn in degrees around the vertical axis: 0 = front facing
//  you, 90 = left spine, 180 = back, 270 = right spine. Used by the crate
//  Spines shelf (tilt to turn) and by Album Details (drag to spin).
//
//  Every record has both faces: the cover photo or a generated sleeve
//  (SNX-100) on the front, and the back photo or a generated back (below).
//  Square corners everywhere (VIS-37).
//

import QuartzCore
import SwiftUI
import SonexShared

struct Vinyl3DView: View {
    let vinyl: VinylEntry
    /// Turn in degrees (any value; wraps).
    let angle: Double
    /// Side of the square sleeve.
    let side: CGFloat
    /// Thickness of the sleeve (spine width).
    let spine: CGFloat
    let spineColor: Color
    /// Stickers on the front cover (tag, for sale, wishlist), if any.
    var stickers: CoverStickers? = nil
    var stickerInset: CGFloat = 8
    var perspective: CGFloat = 0.45

    var body: some View {
        let box = VinylBox(angle: angle, side: side, spine: spine, perspective: perspective)
        // One solid object: every face is placed in the same 3D space (a box
        // `side` × `side` × `spine` centred on the view), turned with it, and
        // projected through one camera, so edges meet exactly at any angle.
        // Faces turned away from the camera are culled.
        ZStack {
            face(.front, box) {
                VinylFrontFace(vinyl: vinyl, stickers: stickers, stickerInset: stickerInset)
            }
            face(.back, box) {
                VinylBackFace(vinyl: vinyl, accent: spineColor)
            }
            face(.left, box) {
                VinylSpineFace(vinyl: vinyl, color: spineColor, length: side, thickness: spine)
            }
            face(.right, box) {
                VinylSpineFace(vinyl: vinyl, color: spineColor, length: side, thickness: spine)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func face<Content: View>(_ which: VinylBox.Face, _ box: VinylBox,
                                     @ViewBuilder content: () -> Content) -> some View {
        let size = box.size(of: which)
        let transform = box.transform(for: which)
        if box.isVisible(which, transform) {
            content()
                .frame(width: size.width, height: size.height)
                .overlay(Color.black.opacity(box.shade(for: which)))
                .projectionEffect(ProjectionTransform(transform))
                .frame(width: size.width, height: size.height)
        }
    }
}

/// The geometry of the sleeve as a box, shared by all four faces.
/// Points use the view's axes (x right, y down) plus z toward the viewer;
/// a positive angle turns the right edge away from you.
struct VinylBox {
    enum Face { case front, back, left, right }

    let angle: Double
    let side: CGFloat
    let spine: CGFloat
    let perspective: CGFloat

    private var theta: CGFloat { CGFloat(angle * .pi / 180) }

    func size(of face: Face) -> CGSize {
        switch face {
        case .front, .back: CGSize(width: side, height: side)
        case .left, .right: CGSize(width: spine, height: side)
        }
    }

    /// The face's own turn inside the box (its outward normal starts at +z).
    private func placementAngle(_ face: Face) -> CGFloat {
        switch face {
        case .front: 0
        case .back: .pi
        case .left: -.pi / 2
        case .right: .pi / 2
        }
    }

    /// How squarely the face points at the camera: 1 head-on, ≤ 0 away.
    func facing(_ face: Face) -> CGFloat { cos(placementAngle(face) + theta) }

    func shade(for face: Face) -> Double {
        let f = max(0, facing(face))
        return Double(1 - f) * (face == .front || face == .back ? 0.35 : 0.3)
    }

    /// Face-local points → its spot on the box → the box's turn → one
    /// camera → back to the face's frame (which is centred on the box).
    func transform(for face: Face) -> CATransform3D {
        let size = size(of: face)
        var t = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0)
        t = CATransform3DConcat(t, Self.rotationY(placementAngle(face)))
        let push: (CGFloat, CGFloat) = switch face {
        case .front: (0, spine / 2)
        case .back: (0, -spine / 2)
        case .left: (-side / 2, 0)
        case .right: (side / 2, 0)
        }
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(push.0, 0, push.1))
        t = CATransform3DConcat(t, Self.rotationY(theta))
        var camera = CATransform3DIdentity
        camera.m34 = -1 / cameraDistance
        t = CATransform3DConcat(t, camera)
        return CATransform3DConcat(t, CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0))
    }

    /// Larger `perspective` = closer camera = stronger depth.
    private var cameraDistance: CGFloat { max(side * 1.2, side * 0.9 / max(perspective, 0.05)) }

    /// Culls faces turned away (their projected corners wind backwards) or
    /// behind the camera.
    func isVisible(_ face: Face, _ t: CATransform3D) -> Bool {
        let size = size(of: face)
        func project(_ x: CGFloat, _ y: CGFloat) -> CGPoint? {
            let w = x * t.m14 + y * t.m24 + t.m44
            guard w > 0.01 else { return nil }
            return CGPoint(x: (x * t.m11 + y * t.m21 + t.m41) / w,
                           y: (x * t.m12 + y * t.m22 + t.m42) / w)
        }
        guard let a = project(0, 0), let b = project(size.width, 0), let c = project(0, size.height)
        else { return false }
        let cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        return cross > 0.5
    }

    /// Width on screen of the whole box at this angle (all eight corners
    /// through the same camera as the faces).
    var projectedWidth: CGFloat {
        let c = cos(theta), s = sin(theta)
        var lo = CGFloat.infinity, hi = -CGFloat.infinity
        for x in [-side / 2, side / 2] {
            for z in [-spine / 2, spine / 2] {
                let xr = x * c + z * s, zr = -x * s + z * c
                let w = max(0.05, 1 - zr / cameraDistance)
                lo = min(lo, xr / w); hi = max(hi, xr / w)
            }
        }
        return hi - lo
    }

    /// The range of angles around `rest` in which the box stays no wider
    /// than `maxWidth` on screen, searched toward the front (0°) and the
    /// back (180°). Used to stop records in a row from overlapping.
    static func turnRange(around rest: Double, maxWidth: CGFloat, side: CGFloat,
                          spine: CGFloat, perspective: CGFloat) -> ClosedRange<Double> {
        func fits(_ a: Double) -> Bool {
            VinylBox(angle: a, side: side, spine: spine, perspective: perspective).projectedWidth <= maxWidth
        }
        guard fits(rest) else { return rest...rest }
        func search(toward limit: Double) -> Double {
            var ok = rest, bad = limit
            if fits(limit) { return limit }
            for _ in 0..<24 {
                let mid = (ok + bad) / 2
                if fits(mid) { ok = mid } else { bad = mid }
            }
            return ok
        }
        return search(toward: 0)...search(toward: 180)
    }

    /// Turn about the vertical axis: x' = x·cos + z·sin, z' = −x·sin + z·cos
    /// (row vectors, as Core Animation multiplies).
    private static func rotationY(_ a: CGFloat) -> CATransform3D {
        var m = CATransform3DIdentity
        m.m11 = cos(a); m.m13 = -sin(a)
        m.m31 = sin(a); m.m33 = cos(a)
        return m
    }
}

// MARK: - Faces

/// The front cover: the photo, or the record's generated sleeve.
struct VinylFrontFace: View {
    let vinyl: VinylEntry
    var stickers: CoverStickers? = nil
    var stickerInset: CGFloat = 8

    var body: some View {
        CoverImage(url: vinyl.coverArtUrl) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                GeneratedSleeveArt(title: vinyl.title, artist: vinyl.artist, recordId: vinyl.id)
            }
        }
        .coverStickers(stickers ?? CoverStickers(isTagged: false, isForSale: false, isWishlisted: false),
                       inset: stickerInset)
        .clipShape(Rectangle())
    }
}

/// The back cover: the owner's photo, or a generated back.
struct VinylBackFace: View {
    let vinyl: VinylEntry
    var accent: Color = .sonexWine

    var body: some View {
        if let url = vinyl.backCoverUrl, !url.isEmpty {
            CoverImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    GeneratedSleeveBack(vinyl: vinyl, accent: accent)
                }
            }
            .clipShape(Rectangle())
        } else {
            GeneratedSleeveBack(vinyl: vinyl, accent: accent)
        }
    }
}

/// A spine: solid color with small artist · album lettering, top to bottom.
struct VinylSpineFace: View {
    let vinyl: VinylEntry
    let color: Color
    let length: CGFloat
    let thickness: CGFloat

    var body: some View {
        let ink = VinylSpineColor.isLight(color) ? Color.sonexEspresso : Color.sonexMilk
        Rectangle()
            .fill(color)
            .overlay(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.18)).frame(width: 1)   // catch-light on the edge
            }
            .overlay {
                if thickness >= 6 {
                    HStack(spacing: 6) {
                        Text(vinyl.artist).fontWeight(.bold)
                        Text("·").opacity(0.6)
                        Text(vinyl.title)
                    }
                    .font(.system(size: max(6, min(9, thickness * 0.36)), weight: .medium))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .frame(width: length - 24, height: thickness)
                    .rotationEffect(.degrees(90))
                }
            }
            .frame(width: thickness, height: length)
    }
}

// MARK: - Generated back cover

/// Default back cover for records without a back photo: cream card stock
/// with the release details set like a sleeve back, a band in the spine
/// color, and the barcode drawn when one is saved. No invented track list.
struct GeneratedSleeveBack: View {
    let vinyl: VinylEntry
    var accent: Color = .sonexWine

    private var details: [(String, String)] {
        var rows: [(String, String)] = []
        if let label = vinyl.label, !label.isEmpty { rows.append(("Label", label)) }
        if let year = vinyl.year { rows.append(("Released", String(year))) }
        if let format = vinyl.format, !format.isEmpty { rows.append(("Format", format)) }
        if let pressing = vinyl.pressing, !pressing.isEmpty { rows.append(("Pressing", pressing)) }
        if let catalog = vinyl.catalogNumber, !catalog.isEmpty { rows.append(("Cat. No.", catalog)) }
        return rows
    }

    var body: some View {
        GeometryReader { geo in
            let u = min(geo.size.width, geo.size.height) / 100     // 1% of the side
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(accent).frame(height: 7 * u)
                VStack(alignment: .leading, spacing: 2.2 * u) {
                    Text(vinyl.artist.uppercased())
                        .font(.system(size: 4.2 * u, weight: .heavy))
                        .tracking(0.4 * u)
                        .lineLimit(1)
                    Text(vinyl.title)
                        .font(.system(size: 7 * u, weight: .black, design: .serif))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    Rectangle().fill(Color.sonexEspresso.opacity(0.5)).frame(height: max(1, 0.3 * u))
                    ForEach(Array(details.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.0.uppercased())
                                .font(.system(size: 2.8 * u, weight: .semibold))
                                .tracking(0.3 * u)
                                .opacity(0.65)
                            Spacer(minLength: 2 * u)
                            Text(row.1)
                                .font(.system(size: 3.4 * u, weight: .semibold, design: .monospaced))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) {
                        Text("SONEX")
                            .font(.system(size: 3.2 * u, weight: .black))
                            .tracking(0.8 * u)
                            .opacity(0.55)
                        Spacer()
                        if let barcode = vinyl.barcode, !barcode.isEmpty {
                            BarcodeMark(digits: barcode, unit: u)
                        }
                    }
                }
                .padding(7 * u)
            }
            .foregroundStyle(Color.sonexEspresso)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .background(Color.sonexMilk)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A decorative barcode from the saved digits (not a scannable symbol).
private struct BarcodeMark: View {
    let digits: String
    let unit: CGFloat

    var body: some View {
        VStack(spacing: 0.6 * unit) {
            HStack(spacing: 0.35 * unit) {
                ForEach(Array(digits.unicodeScalars.enumerated()), id: \.offset) { _, scalar in
                    let d = CGFloat((scalar.value % 10) + 1)
                    Rectangle().frame(width: 0.18 * unit * (d.truncatingRemainder(dividingBy: 3) + 1))
                    Rectangle().frame(width: 0.18 * unit).opacity(d > 5 ? 1 : 0)
                }
            }
            .frame(height: 7 * unit)
            Text(digits)
                .font(.system(size: 2.4 * unit, design: .monospaced))
        }
        .padding(1.2 * unit)
        .background(Color.white)
        .accessibilityHidden(true)
    }
}

// MARK: - Spine color

/// A record's spine is a solid color taken from its cover's left edge
/// (average of the leftmost 4%), or a stable fallback tone.
enum VinylSpineColor {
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
        tones[Int(SleeveDesign.fnv1a64(id) % UInt64(tones.count))]
    }

    /// The edge color when the cover is loaded, else the fallback tone.
    static func color(for vinyl: VinylEntry, image: UIImage?) -> Color {
        if let url = vinyl.coverArtUrl, let image, let edge = edgeColor(of: image, key: url) {
            return Color(uiColor: edge)
        }
        return palette(for: vinyl.id)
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
