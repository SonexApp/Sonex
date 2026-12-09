//
//  OnboardingMocks.swift
//  Sonex
//
//  SNX-96: the small mock screens on the tab tour cards, drawn with the app's
//  own components (PaintedCrateView, CoverImage, AvatarView, SonexCard) and
//  OnboardingSampleData only. They're pictures: VoiceOver reads the card's
//  text instead.
//

import SwiftUI
import SonexShared

/// Which mock a tour card shows.
enum OnboardingMock {
    case addRecord, spinTag
    case crates, crateViews, saleAndWishlist
    case map, postTypes, filters
    case offers, quickSwap, complete
    case profile, myCode, wishlistAndClaims
}

struct OnboardingMockView: View {
    let mock: OnboardingMock
    private typealias Sample = OnboardingSampleData

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 240)
            .background(Color.sonexEspresso.opacity(0.85), in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color.sonexMilk.opacity(0.12)))
            // A fixed-size picture: the card text below carries the meaning
            // and grows with Dynamic Type.
            .dynamicTypeSize(.large)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        switch mock {
        case .addRecord:         addRecord
        case .spinTag:           spinTag
        case .crates:            crates
        case .crateViews:        crateViews
        case .saleAndWishlist:   saleAndWishlist
        case .map:               map
        case .postTypes:         postTypes
        case .filters:           filters
        case .offers:            exchanges([Sample.offer, Sample.counter])
        case .quickSwap:         quickSwap
        case .complete:          complete
        case .profile:           profile
        case .myCode:            myCode
        case .wishlistAndClaims: wishlistAndClaims
        }
    }

    // MARK: Tap

    private var addRecord: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                Text("Search records").foregroundStyle(Color.sonexMilk.opacity(0.6))
                Spacer()
                Image(systemName: "barcode.viewfinder").foregroundStyle(Color.sonexAccent)
                Image(systemName: "camera.fill").foregroundStyle(Color.sonexAccent)
            }
            .padding(12)
            .background(Color.sonexInputBackground, in: Capsule())
            ForEach(Sample.records.prefix(2)) { record in
                HStack(spacing: 12) {
                    SampleCover(record: record, size: 48)
                    recordText(record)
                    Spacer()
                    Text("Add")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.sonexEspresso)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(Color.sonexAccent, in: Capsule())
                }
            }
        }
    }

    private var spinTag: some View {
        HStack(spacing: 20) {
            SampleCover(record: Sample.records[0], size: 120)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "wave.3.right.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(Color.sonexEspresso, Color.sonexAccent)
                        .offset(x: 10, y: 10)
                }
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.sonexAccent)
                Text("Hold near the tag")
                    .font(.subheadline.weight(.semibold))
                Text("Opens \(Sample.records[0].title)")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
            }
        }
    }

    // MARK: Crates

    private var crates: some View {
        HStack(alignment: .bottom, spacing: 12) {
            ForEach(Sample.crates) { crate in
                VStack(spacing: 6) {
                    PaintedCrateView(name: crate.name, recordCount: crate.count)
                    Text(crate.name).font(.caption.weight(.semibold)).lineLimit(1)
                }
            }
        }
    }

    private var crateViews: some View {
        HStack(alignment: .top, spacing: 12) {
            layoutPanel("Stack", icon: "square.stack") {
                ZStack {
                    ForEach(0..<3) { i in
                        SampleCover(record: Sample.records[i], size: 60)
                            .offset(x: CGFloat(i) * 5, y: CGFloat(i) * -7)
                    }
                }
            }
            layoutPanel("Scatter", icon: "rectangle.on.rectangle.angled") {
                ZStack {
                    ForEach(0..<4) { i in
                        SampleCover(record: Sample.records[i], size: 40)
                            .rotationEffect(.degrees([-12, 8, -4, 14][i]))
                            .offset(x: [-16, 18, -10, 14][i], y: [-18, -12, 18, 16][i])
                    }
                }
            }
            layoutPanel("Spines", icon: "books.vertical") {
                HStack(spacing: 3) {
                    ForEach(Sample.records) { record in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(record.color)
                            .frame(width: 9, height: 72)
                    }
                }
            }
        }
    }

    private func layoutPanel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 10) {
            content().frame(height: 96)
            Label(title, systemImage: icon).font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.sonexSurface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var saleAndWishlist: some View {
        HStack(alignment: .bottom, spacing: 20) {
            ForEach([Sample.forSale, Sample.wishlist]) { crate in
                VStack(spacing: 6) {
                    PaintedCrateView(name: crate.name, recordCount: crate.count)
                        .overlay(alignment: .topTrailing) {
                            if crate.name == Sample.forSale.name {
                                Text("$24")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.sonexEspresso)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Color.sonexAccent, in: Capsule())
                            }
                        }
                    Text(crate.name).font(.caption.weight(.semibold))
                }
                .frame(width: 110)
            }
        }
    }

    // MARK: Discover

    private var map: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(Color.sonexSurface)
                // Streets
                Path { p in
                    for f in [0.2, 0.45, 0.8] {
                        p.move(to: CGPoint(x: 0, y: geo.size.height * f))
                        p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height * (f + 0.08)))
                    }
                    for f in [0.35, 0.65] {
                        p.move(to: CGPoint(x: geo.size.width * f, y: 0))
                        p.addLine(to: CGPoint(x: geo.size.width * (f - 0.05), y: geo.size.height))
                    }
                }
                .stroke(Color.sonexMilk.opacity(0.12), lineWidth: 6)
                Circle()
                    .fill(Color.sonexInfo)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Color.sonexMilk, lineWidth: 2))
                    .position(x: geo.size.width * 0.48, y: geo.size.height * 0.45)
                ForEach(Sample.mapPins, id: \.0) { type, point in
                    pin(type)
                        .position(x: geo.size.width * point.x, y: geo.size.height * point.y)
                }
            }
        }
        .frame(height: 208)
    }

    private func pin(_ type: DiscoverPostType) -> some View {
        Image(systemName: type.icon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: 32, height: 32)
            .background(type.color, in: Circle())
            .overlay(Circle().stroke(Color.sonexEspresso, lineWidth: 2))
    }

    private var postTypes: some View {
        let types: [DiscoverPostType] = [.crateDrop, .recordSwap, .collectionSale, .recordStore, .djSet, .event]
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(types, id: \.self) { type in
                HStack(spacing: 8) {
                    pin(type)
                    Text(type.displayName).font(.caption.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(Color.sonexSurface, in: Capsule())
            }
        }
    }

    private var filters: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(Sample.radiusChips, id: \.self) { chip in
                    chipLabel(chip, selected: chip == "1 mi")
                }
                Spacer(minLength: 0)
                chipLabel("Following", icon: "person.2.fill", selected: true)
            }
            ForEach(Sample.posts) { post in
                HStack(spacing: 12) {
                    pin(post.type)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(post.title).font(.subheadline.weight(.semibold))
                        Text(post.detail).font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.7))
                    }
                    Spacer()
                    AvatarView(user: post.author, size: 30)
                }
                .padding(10)
                .background(Color.sonexSurface, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func chipLabel(_ title: String, icon: String? = nil, selected: Bool) -> some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(selected ? Color.sonexEspresso : Color.sonexMilk)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(selected ? Color.sonexAccent : Color.sonexSurface, in: Capsule())
    }

    // MARK: Exchanges

    private func exchanges(_ items: [OnboardingSampleData.Exchange]) -> some View {
        VStack(spacing: 10) {
            ForEach(items) { exchangeRow($0) }
        }
    }

    private func exchangeRow(_ exchange: OnboardingSampleData.Exchange) -> some View {
        HStack(spacing: 12) {
            SampleCover(record: exchange.record, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(exchange.record.title).font(.subheadline.weight(.semibold))
                Text(exchange.summary).font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.75))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                AvatarView(user: exchange.counterpart, size: 26)
                Text(exchange.status).font(.caption2.weight(.bold)).foregroundStyle(exchange.statusTint)
            }
        }
        .padding(10)
        .background(Color.sonexSurface, in: RoundedRectangle(cornerRadius: 12))
    }

    private var quickSwap: some View {
        HStack(spacing: 16) {
            sampleQRCode(size: 110)
                .overlay {
                    // Viewfinder corners: the seller scanning your code.
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.sonexAccent, style: StrokeStyle(lineWidth: 3, dash: [22, 60]))
                        .padding(-8)
                }
            VStack(alignment: .leading, spacing: 8) {
                Label("Quick Swap", systemImage: "bolt.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.sonexAccent)
                HStack(spacing: -8) {
                    ForEach(Sample.records.prefix(3)) { SampleCover(record: $0, size: 36) }
                }
                Text("3 records · $45").font(.caption)
                Text("You confirm first").font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.7))
            }
        }
    }

    private var complete: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 40))
                .foregroundStyle(Color.sonexNeon)
            Text("Swap Complete!").font(.headline)
            exchangeRow(Sample.completed)
        }
    }

    // MARK: Profile

    private var profile: some View {
        VStack(spacing: 8) {
            AvatarView(user: Sample.me, size: 64)
            Text(Sample.me.displayName ?? "").font(.headline)
            SignaturePill()
            Text("@\(Sample.me.username)").font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.75))
            HStack(spacing: 24) {
                stat("Crates", 5)
                stat("Exchanges", 9)
                stat("Following", 32)
            }
            .padding(.top, 4)
        }
    }

    private func stat(_ title: String, _ value: Int) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.headline)
            Text(title).font(.caption2).foregroundStyle(Color.sonexMilk.opacity(0.7))
        }
    }

    private var myCode: some View {
        VStack(spacing: 10) {
            sampleQRCode(size: 130)
            Text("Show this to the seller").font(.subheadline.weight(.semibold))
        }
    }

    private var wishlistAndClaims: some View {
        VStack(spacing: 10) {
            SonexCard(title: "Wishlist offer", trailing: "$18") {
                HStack(spacing: 10) {
                    SampleCover(record: Sample.records[2], size: 36)
                    Text("@samspins has \(Sample.records[2].title)").font(.caption)
                }
            }
            SonexCard(title: "Business claim", tint: .sonexInfo, trailing: "In review") {
                HStack(spacing: 10) {
                    pin(.recordStore)
                    Text("Groove Street Records").font(.caption)
                }
            }
        }
    }

    // MARK: Pieces

    private func recordText(_ record: OnboardingSampleData.Record) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(record.title).font(.subheadline.weight(.semibold))
            Text(record.artist).font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.7))
        }
    }

    /// A QR code of a fixed sample string (not a real profile code).
    private func sampleQRCode(size: CGFloat) -> some View {
        Group {
            if let image = QRCodeImage.make("sonex-tour-sample", scale: 6) {
                Image(uiImage: image).interpolation(.none).resizable()
            } else {
                Image(systemName: "qrcode").resizable().foregroundStyle(Color.sonexEspresso)
            }
        }
        .scaledToFit()
        .padding(8)
        .frame(width: size, height: size)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// A sample record's sleeve: the real CoverImage with no URL, so it always
/// shows its placeholder (the record's color with a little vinyl label).
private struct SampleCover: View {
    let record: OnboardingSampleData.Record
    let size: CGFloat

    var body: some View {
        CoverImage(url: nil) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
        .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [record.color, record.color.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(Color.sonexEspresso.opacity(0.85))
                .frame(width: size * 0.5, height: size * 0.5)
                .overlay(Circle().fill(Color.sonexMilk).frame(width: size * 0.14, height: size * 0.14))
        }
    }
}
