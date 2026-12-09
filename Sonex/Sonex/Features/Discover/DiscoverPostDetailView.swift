//
//  DiscoverPostDetailView.swift
//  Sonex
//
//  VIS-18 (owner, Dec 1): Discover post details, redesigned to be more modern
//  and engaging. A full-bleed hero in the post type's color (or the featured
//  record's cover), a live status chip, the author up front, one row of
//  actions (RSVP, Browse Crate, Directions, Website), then cards: About,
//  When (calendar tile), Where (mini map), the featured record, the crate
//  as a strip of covers, and RSVP counts.
//
//  Privacy rules are unchanged (SNX-27): private types only show an exact
//  address / map to the people the server shares it with.
//
//  SNX-95/97: a venue a business has claimed shows "Claimed by @username"
//  linking to that profile. It's separate from the author rule (VIS-19):
//  venues still never show who posted them.
//
//  🐞 BUG-51 (found Dec 1): the featured record and the linked crate were
//  looked up in the *viewer's* crates, so someone else's Scouting post or
//  Special Event showed "Unknown Record". Both are now read by id.
//

import SwiftUI
import MapKit
import Supabase
import Combine
import SonexShared

struct DiscoverPostDetailView: View {
    /// Reloaded after the author edits it.
    @State private var post: DiscoverPost
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let dbManager = SonexDBManager.shared

    @State private var viewerId: String?
    @State private var author: SonexUser?
    /// SNX-95: the business that claimed this venue, if any.
    @State private var claimer: SonexUser?
    @State private var userRSVP: EventRSVP?
    @State private var goingCount = 0
    @State private var interestedCount = 0
    @State private var isLoadingRSVP = false
    @State private var linkedRecord: VinylEntry?
    @State private var recordMissing = false
    @State private var linkedCrate: Crate?
    @State private var crateRecords: [VinylEntry] = []
    @State private var showingCrate = false
    @State private var detailsRecord: VinylEntry?
    @State private var showingRSVPSheet = false
    @State private var hasReportedClosed = false
    @State private var showingReportClosedConfirm = false
    @State private var isReportingClosed = false
    @State private var showingReport = false
    @State private var showingDeleteConfirm = false
    @State private var isDeleting = false
    @State private var actionError: String?
    @State private var now = Date()
    @State private var showingEdit = false
    @State private var viewerIsBusiness = false
    @State private var showingClaim = false

    init(post: DiscoverPost) {
        _post = State(initialValue: post)
    }

    private var tint: Color { post.type.color }

    /// Venues and anything posted by the Sonex team's "admin" account show no
    /// author and no link to that account's profile (owner, Dec 1).
    private var showsAuthorLink: Bool {
        guard post.type.showsAuthor, let author else { return false }
        return !SonexAccounts.isTeam(username: author.username)
    }
    private var isAuthor: Bool { viewerId != nil && post.authorId == viewerId }
    private var canReport: Bool { viewerId != nil && !isAuthor && !post.type.isPermanentVenue }

    var body: some View {
        NavigationStack {
            ZStack {
                SonexBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        hero
                        VStack(alignment: .leading, spacing: 18) {
                            if showsAuthorLink { authorRow }
                            if post.type.isPermanentVenue { venueClaimSection }
                            actionBar
                            if let text = post.description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                                card(title: "About") {
                                    Text(text)
                                        .font(.body)
                                        .foregroundStyle(Color.sonexMilk.opacity(0.85))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            whenCard
                            whereCard
                            recordCard
                            crateCard
                            if post.type.supportsRSVP { rsvpCard }
                            if post.type.isPermanentVenue { venueFooter }
                            authorExpiryNote
                        }
                        .padding(.horizontal, 16)
                    }
                    .padding(.bottom, 32)
                }
                .ignoresSafeArea(edges: .top)
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.sonexMilk)
                }
                if canReport || isAuthor {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            if isAuthor {
                                Button { showingEdit = true } label: {
                                    Label("Edit Post", systemImage: "pencil")
                                }
                                Button(role: .destructive) { showingDeleteConfirm = true } label: {
                                    Label("Delete Post", systemImage: "trash")
                                }
                            } else {
                                Button { showingReport = true } label: {
                                    Label("Report Post", systemImage: "exclamationmark.bubble")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(Color.sonexMilk)
                        }
                        .accessibilityLabel("More options")
                        .disabled(isDeleting)
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task { await load() }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { now = $0 }
        .sheet(isPresented: $showingReport) {
            ReportSheet(target: .post, targetId: post.id, subject: post.title ?? post.type.displayName)
        }
        .sheet(isPresented: $showingRSVPSheet) {
            RSVPView(post: post, currentRSVP: userRSVP) { newRSVP in
                userRSVP = newRSVP
                Task { await loadRSVPCounts() }
            }
        }
        .sheet(isPresented: $showingCrate) {
            if let linkedCrate { PublicCrateView(crate: linkedCrate) }
        }
        .sheet(item: $detailsRecord) { AlbumDetailsView(vinyl: $0) }
        // Your own post: edit it here (owner, Dec 1).
        .sheet(isPresented: $showingClaim) { ClaimBusinessView(post: post) }
        .sheet(isPresented: $showingEdit) {
            // VIS-25: the full editor (the New Post sheet in edit mode).
            CreateDiscoverPostView(viewModel: nil, editing: post) {
                Task { await reloadPost() }
            }
        }
        .confirmationDialog("Delete this post?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
            Button("Delete Post", role: .destructive) { Task { await deletePost() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It's removed from the map and your profile.")
        }
        .confirmationDialog("Report \(post.title ?? "this place") as permanently closed?",
                            isPresented: $showingReportClosedConfirm, titleVisibility: .visible) {
            Button("Report Closed", role: .destructive) { Task { await reportClosed() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The Sonex team will check and remove it from the map if it has closed.")
        }
        .errorAlert($actionError)
    }

    // MARK: - Hero

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            heroBackground
                .frame(height: 300)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(
                    LinearGradient(colors: [.black.opacity(0.15), .clear, .black.opacity(0.85)],
                                   startPoint: .top, endPoint: .bottom)
                )

            VStack(alignment: .leading, spacing: 10) {
                Label(post.type.displayName.uppercased(), systemImage: post.type.icon)
                    .font(.caption.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(Color.sonexEspresso)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(tint, in: Capsule())

                Text(post.title ?? post.type.displayName)
                    .font(.system(.largeTitle, design: .serif).weight(.bold))
                    .foregroundStyle(Color.sonexMilk)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                    .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
                    .accessibilityAddTraits(.isHeader)

                if let status { statusChip(status) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
    }

    @ViewBuilder
    private var heroBackground: some View {
        if let cover = linkedRecord?.coverArtUrl {
            CachedAsyncImageView(url: cover) { tint }
                .scaledToFill()
                .blur(radius: 18)
                .overlay(tint.opacity(0.25))
        } else if let cover = crateRecords.first?.coverArtUrl {
            CachedAsyncImageView(url: cover) { tint }
                .scaledToFill()
                .blur(radius: 22)
                .overlay(tint.opacity(0.3))
        } else {
            ZStack {
                LinearGradient(colors: [tint, tint.opacity(0.55), Color.sonexEspresso],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
                Image(systemName: post.type.icon)
                    .font(.system(size: 190, weight: .bold))
                    .foregroundStyle(Color.sonexMilk.opacity(0.12))
                    .rotationEffect(.degrees(-12))
                    .offset(x: 110, y: -10)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: - Status

    private enum Status {
        case live(until: Date?)
        case upcoming(Date)
        case endsSoon(Date)
        case ended

        var color: Color {
            switch self {
            case .live: return .sonexNeon
            case .upcoming: return .sonexMilk
            case .endsSoon: return .sonexWarning
            case .ended: return .sonexError
            }
        }
    }

    private var status: Status? {
        if post.type.isPermanentVenue { return nil }
        if let start = post.startDate {
            if start > now { return .upcoming(start) }
            if let end = post.endDate, end <= now { return .ended }
            return .live(until: post.endDate)
        }
        if let end = post.endDate { return end > now ? .endsSoon(end) : .ended }
        return nil
    }

    private func statusChip(_ status: Status) -> some View {
        let text: String
        switch status {
        case .live(let until):
            text = until.map { "LIVE NOW · until \($0.formatted(date: .omitted, time: .shortened))" } ?? "LIVE NOW"
        case .upcoming(let start):
            text = "Starts \(start.formatted(.relative(presentation: .named)))"
        case .endsSoon(let end):
            text = "Ends \(end.formatted(.relative(presentation: .named)))"
        case .ended:
            text = "Ended"
        }
        return HStack(spacing: 6) {
            Circle().fill(status.color).frame(width: 8, height: 8)
                .shadow(color: status.color, radius: reduceMotion ? 0 : 4)
            Text(text).font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(Color.sonexMilk)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
    }

    // MARK: - Author

    private var authorRow: some View {
        NavigationLink(destination: UserDetailsView(userId: post.authorId ?? "")) {
            HStack(spacing: 12) {
                AvatarView(user: author, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(author.map { $0.displayName ?? $0.username } ?? "…")
                        .font(.headline)
                        .foregroundStyle(Color.sonexMilk)
                    Text(postedLine)
                        .font(.caption)
                        .foregroundStyle(Color.sonexMilk.opacity(0.6))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk.opacity(0.4))
            }
            .padding(12)
            .background(Color.sonexMilk.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(post.authorId == nil)
        .accessibilityHint("Opens their profile")
    }

    // MARK: - Venue claim (SNX-95/97)

    @ViewBuilder
    private var venueClaimSection: some View {
        if let claimedBy = post.claimedBy {
            // Same profile link as the author row.
            NavigationLink(destination: UserDetailsView(userId: claimedBy)) {
                HStack(spacing: 12) {
                    AvatarView(user: claimer, size: 36)
                    Text(claimer.map { "Claimed by @\($0.username)" } ?? "Claimed by the business")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk)
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk.opacity(0.4))
                        .accessibilityHidden(true)
                }
                .padding(12)
                .frame(minHeight: 44)
                .background(Color.sonexMilk.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens their profile")
        } else if viewerIsBusiness {
            // SNX-97: Business accounts can claim an unclaimed venue.
            Button { showingClaim = true } label: {
                Label("Claim this venue", systemImage: "checkmark.seal")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Color.sonexMilk.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Sends a claim to the Sonex team for review")
        }
    }

    private var postedLine: String {
        var parts: [String] = []
        if let handle = author?.username { parts.append("@\(handle)") }
        if let created = SonexDate.parse(post.createdAt) {
            parts.append("posted \(created.formatted(.relative(presentation: .named)))")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Actions

    private var canOpenInMaps: Bool {
        (!post.type.hasHiddenAddress || post.privateLocation != nil)
            && (post.visibleLatitude != nil || post.visibleAddress != nil)
    }

    @ViewBuilder
    private var actionBar: some View {
        let hasActions = isAuthor || post.type.supportsRSVP || linkedCrate != nil || canOpenInMaps || post.websiteURL != nil
        if hasActions {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    if isAuthor {
                        actionPill("Edit Details", icon: "pencil", primary: false) { showingEdit = true }
                    }
                    if post.type.supportsRSVP && status.map({ if case .ended = $0 { false } else { true } }) ?? true {
                        actionPill(userRSVP?.status.displayName ?? "RSVP",
                                   icon: userRSVP?.status.icon ?? "hand.raised.fill",
                                   primary: userRSVP == nil) { showingRSVPSheet = true }
                            .disabled(isLoadingRSVP)
                    }
                    if linkedCrate != nil {
                        actionPill("Browse Crate", icon: "square.stack.3d.up.fill",
                                   primary: !post.type.supportsRSVP) { showingCrate = true }
                    }
                    if canOpenInMaps {
                        actionPill("Directions", icon: "arrow.triangle.turn.up.right.diamond.fill", primary: false) { openInMaps() }
                    }
                    if let website = post.websiteURL {
                        actionPill("Website", icon: "safari", primary: false) { UIApplication.shared.open(website) }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func actionPill(_ title: String, icon: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(primary ? Color.sonexEspresso : Color.sonexMilk)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(primary ? AnyShapeStyle(Color.sonexNeon) : AnyShapeStyle(Color.sonexMilk.opacity(0.1)),
                            in: Capsule())
                .overlay(Capsule().strokeBorder(Color.sonexMilk.opacity(primary ? 0 : 0.15)))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Cards

    private func card<Content: View>(title: String, trailing: String? = nil,
                                    @ViewBuilder content: () -> Content) -> some View {
        SonexCard(title: title, tint: tint, trailing: trailing, content: content)
    }

    @ViewBuilder
    private var whenCard: some View {
        if let start = post.startDate {
            card(title: "When") {
                HStack(spacing: 14) {
                    VStack(spacing: 0) {
                        Text(start.formatted(.dateTime.month(.abbreviated)).uppercased())
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(Color.sonexEspresso)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3)
                            .background(tint)
                        Text(start.formatted(.dateTime.day()))
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.sonexEspresso)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.sonexMilk)
                    }
                    .frame(width: 58, height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(start.formatted(.dateTime.weekday(.wide)))
                            .font(.headline)
                            .foregroundStyle(Color.sonexMilk)
                        Text(timeRange(start: start, end: post.endDate))
                            .font(.subheadline)
                            .foregroundStyle(Color.sonexMilk.opacity(0.75))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func timeRange(start: Date, end: Date?) -> String {
        let s = start.formatted(date: .omitted, time: .shortened)
        guard let end else { return s }
        if Calendar.current.isDate(start, inSameDayAs: end) {
            return "\(s) – \(end.formatted(date: .omitted, time: .shortened))"
        }
        return "\(s) – \(end.formatted(.dateTime.month(.abbreviated).day().hour().minute()))"
    }

    @ViewBuilder
    private var whereCard: some View {
        let hidden = post.type.hasHiddenAddress && post.privateLocation == nil
        if hidden || post.visibleAddress != nil || post.visibleLatitude != nil {
            card(title: "Where") {
                if !hidden, let lat = post.visibleLatitude, let lng = post.visibleLongitude {
                    let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: coordinate, span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)))) {
                        Marker(post.title ?? post.type.displayName, systemImage: post.type.icon, coordinate: coordinate)
                            .tint(tint)
                    }
                    // BUG-56b: a new place after an edit re-centers the map.
                    .id("\(lat),\(lng)")
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .allowsHitTesting(false)
                    .overlay(alignment: .bottomTrailing) {
                        if canOpenInMaps {
                            Button(action: openInMaps) {
                                Label("Open in Maps", systemImage: "map.fill")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            .foregroundStyle(Color.sonexMilk)
                            .padding(8)
                        }
                    }
                    .accessibilityLabel("Map of the location")
                }
                if let address = post.visibleAddress {
                    Label(address, systemImage: "mappin.and.ellipse")
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexMilk.opacity(0.85))
                        .textSelection(.enabled)
                } else if hidden {
                    Label(post.type == .collectionSale
                          ? "The address is shared when the sale starts."
                          : "The exact spot is hidden for privacy. The map pin is approximate.",
                          systemImage: "lock.fill")
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexMilk.opacity(0.7))
                }
            }
        }
    }

    @ViewBuilder
    private var recordCard: some View {
        if post.type.supportsRecordLinking, post.recordId != nil {
            card(title: post.type == .event ? "Featured Record" : "Looking For") {
                if let record = linkedRecord {
                    Button { detailsRecord = record } label: {
                        HStack(spacing: 14) {
                            CachedAsyncImageView(url: record.coverArtUrl) {
                                RoundedRectangle(cornerRadius: CoverStyle.cornerRadius).fill(Color.sonexSurfaceElevated)
                            }
                            .scaledToFill()
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                            .shadow(color: .black.opacity(0.5), radius: 8, y: 4)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.title).font(.headline).foregroundStyle(Color.sonexMilk).lineLimit(2)
                                Text(record.artist).font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.7)).lineLimit(1)
                                if let year = record.year {
                                    Text(String(year)).font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.5))
                                }
                                if record.forSale, let price = record.askingPrice, record.ownerId != viewerId {
                                    Text("For sale · $\(price, specifier: "%.2f")")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.sonexNeon)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.4))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the record")
                } else if recordMissing {
                    Text("This record is no longer available.")
                        .font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.6))
                } else {
                    ProgressView().tint(tint).frame(maxWidth: .infinity, minHeight: 96)
                }
            }
        }
    }

    @ViewBuilder
    private var crateCard: some View {
        if let crate = linkedCrate {
            card(title: post.type == .crateDrop ? "In the Crate" : "Linked Crate",
                 trailing: "\(crateRecords.count) record\(crateRecords.count == 1 ? "" : "s")") {
                if crateRecords.isEmpty {
                    Text("Nothing in \(crate.name) right now.")
                        .font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.6))
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(crateRecords.prefix(10)) { record in
                                Button { detailsRecord = record } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        CachedAsyncImageView(url: record.coverArtUrl) {
                                            RoundedRectangle(cornerRadius: CoverStyle.cornerRadius).fill(Color.sonexSurfaceElevated)
                                        }
                                        .scaledToFill()
                                        .frame(width: 104, height: 104)
                                        .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                                        Text(record.title).font(.caption.weight(.semibold))
                                            .foregroundStyle(Color.sonexMilk).lineLimit(1)
                                        if let price = record.askingPrice, record.forSale {
                                            Text("$\(price, specifier: "%.0f")").font(.caption2.weight(.bold))
                                                .foregroundStyle(Color.sonexNeon)
                                        }
                                    }
                                    .frame(width: 104, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(record.title) by \(record.artist)")
                            }
                        }
                    }
                    Button { showingCrate = true } label: {
                        Label("Dig through the crate", systemImage: "hand.draw")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint)
                    }
                }
            }
        }
    }

    private var rsvpCard: some View {
        card(title: "Who's Coming") {
            HStack(spacing: 0) {
                countColumn(goingCount, "Going")
                Divider().frame(height: 36).overlay(Color.sonexMilk.opacity(0.15))
                countColumn(interestedCount, "Interested")
            }
            if let rsvp = userRSVP {
                Label("You're \(rsvp.status.displayName.lowercased())", systemImage: rsvp.status.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(rsvp.status.color)
            }
        }
    }

    private func countColumn(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(Color.sonexMilk)
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var venueFooter: some View {
        if hasReportedClosed {
            Label("You reported this place as closed. Thanks!", systemImage: "checkmark.circle")
                .font(.footnote).foregroundStyle(Color.sonexMilk.opacity(0.6))
        } else {
            Button(role: .destructive) { showingReportClosedConfirm = true } label: {
                Label(isReportingClosed ? "Reporting…" : "Report permanently closed", systemImage: "exclamationmark.bubble")
                    .font(.footnote)
            }
            .disabled(isReportingClosed)
        }
    }

    /// Crate drops / scouting: when it comes down, for the author only (owner, Nov 20).
    @ViewBuilder
    private var authorExpiryNote: some View {
        if isAuthor, post.startDate == nil, let end = post.endDate {
            Label(end > now ? "Comes down \(end.formatted(.relative(presentation: .named))) · only you see this"
                            : "Expired · only you see this",
                  systemImage: "clock")
                .font(.footnote)
                .foregroundStyle(Color.sonexMilk.opacity(0.55))
        }
    }

    // MARK: - Data

    private func load() async {
        viewerId = try? await dbManager.getCurrentSonexUserId()
        if post.type.isPermanentVenue, post.claimedBy == nil {
            viewerIsBusiness = (try? await dbManager.fetchCurrentUser())?.isBusiness ?? false
        }
        let authorId = post.type.showsAuthor ? post.authorId : nil
        async let recordTask: Void = loadLinkedRecord()
        async let crateTask: Void = loadLinkedCrate()
        async let rsvpTask: Void = loadRSVP()
        if let authorId { author = try? await dbManager.fetchUserById(authorId) }
        if post.type.isPermanentVenue, let claimedBy = post.claimedBy {
            claimer = try? await dbManager.fetchUserById(claimedBy)
        }
        _ = await (recordTask, crateTask, rsvpTask)
        if post.type.isPermanentVenue {
            hasReportedClosed = await dbManager.hasReportedVenueClosed(postId: post.id)
        }
    }

    /// BUG-51: by id, so it works for other people's posts.
    private func loadLinkedRecord() async {
        guard post.type.supportsRecordLinking, let id = post.recordId else { return }
        let rows: [VinylEntry]? = try? await dbManager.supabase
            .from("vinyl_entries").select().eq("id", value: id).limit(1).execute().value
        linkedRecord = rows?.first
        recordMissing = linkedRecord == nil
    }

    private var linkedCrateId: String? {
        post.crateId ?? post.metadataCrateId
    }

    /// BUG-51: the crate row is read by id (crates are readable to signed-in
    /// users), not looked up among the viewer's own crates.
    private func loadLinkedCrate() async {
        guard post.type.supportsCrateLinking, let id = linkedCrateId else { return }
        nonisolated struct Row: Decodable, Sendable {
            let id: String
            let owner_id: String?
            let name: String
            let for_sale: Bool?
        }
        guard let row = (try? await dbManager.supabase.from("crates")
                .select("id, owner_id, name, for_sale").eq("id", value: id).limit(1)
                .execute().value as [Row])?.first else { return }
        var crate = Crate(owner_id: row.owner_id ?? "", name: row.name, sortOrder: 0,
                          createdAt: post.createdAt ?? "", for_sale: row.for_sale ?? false)
        crate.id = row.id
        let entries = (try? await dbManager.fetchVinylEntries(inCrate: row.id)) ?? []
        // A For Sale crate (Crate Drops, SNX-82) shows only listed, priced records.
        crateRecords = crate.for_sale || crate.name == "For Sale"
            ? entries.filter { $0.forSale && ($0.askingPrice ?? 0) > 0 }
            : entries
        linkedCrate = crate
    }

    private func loadRSVP() async {
        guard post.type.supportsRSVP else { return }
        isLoadingRSVP = true
        defer { isLoadingRSVP = false }
        userRSVP = try? await dbManager.getCurrentUserRSVP(for: post.id)
        await loadRSVPCounts()
    }

    private func loadRSVPCounts() async {
        guard let rsvps = try? await dbManager.fetchRSVPs(for: post.id) else { return }
        withAnimation {
            goingCount = rsvps.filter { $0.status == .going }.count
            interestedCount = rsvps.filter { $0.status == .interested }.count
        }
    }

    /// Re-reads the post after an edit (through RLS, with the private location
    /// the server shares with this viewer).
    private func reloadPost() async {
        let rows: [DiscoverPost]? = try? await dbManager.supabase
            .from("discover_posts").select(DiscoverPost.selectWithLocation)
            .eq("id", value: post.id).limit(1).execute().value
        if let fresh = rows?.first { post = fresh }
    }

    // MARK: - Actions

    private func openInMaps() {
        let name = post.title ?? post.type.displayName
        if let lat = post.visibleLatitude, let lng = post.visibleLongitude {
            let item = MKMapItem(location: CLLocation(latitude: lat, longitude: lng), address: nil)
            item.name = name
            item.openInMaps()
        } else if let address = post.visibleAddress {
            var components = URLComponents(string: "https://maps.apple.com/")
            components?.queryItems = [URLQueryItem(name: "q", value: address)]
            if let url = components?.url { UIApplication.shared.open(url) }
        }
    }

    private func reportClosed() async {
        isReportingClosed = true
        defer { isReportingClosed = false }
        do {
            try await dbManager.reportVenueClosed(postId: post.id)
            hasReportedClosed = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func deletePost() async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await dbManager.deactivateDiscoverPost(post.id)
            NotificationCenter.default.post(name: .userStatsDidChange, object: nil)
            dismiss()
        } catch {
            actionError = error.localizedDescription
        }
    }
}
