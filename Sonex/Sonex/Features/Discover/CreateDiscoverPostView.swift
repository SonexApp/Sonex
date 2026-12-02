//
//  CreateDiscoverPostView.swift
//  Sonex
//
//  VIS-20 (owner, Dec 1): the New Discover Post sheet, redesigned to match
//  the post details (VIS-18) and to be easier to follow:
//    1. Pick a type from a grid of tiles (Signature types show a lock).
//    2. A live preview of the post as others will see it.
//    3. Only the cards that type needs: the record, the crate, when, where,
//       details, how long it stays up.
//    4. A pinned Post button that says what's still missing.
//  Rules are unchanged: Crate Drops use the For Sale crate (SNX-82), Scouting
//  picks from the wishlist, Special Events can feature an owned record,
//  private types keep their exact location private (SNX-27).
//
//  VIS-25 (owner, Dec 1): the same sheet edits an existing post (`editing`):
//  the type is fixed, everything else is prefilled and can be changed (time,
//  place, crate, record, title, description, how long it stays up).
//
//  Removed: the "Allow RSVPs" switch (it never did anything; event posts
//  always take RSVPs) and the "Upgrade to Sonex Signature" button that had
//  no action (D-12: no purchase in v1.0).
//

import SwiftUI
import MapKit
import Supabase
import SonexShared

struct CreateDiscoverPostView: View {
    /// The Discover map's model (current location, refresh after posting).
    /// Nil when editing from post details.
    var viewModel: DiscoverViewModel?
    /// The post being edited, or nil for a new post.
    var editing: DiscoverPost? = nil
    /// Called after an edit is saved.
    var onSaved: (() -> Void)? = nil
    @Environment(TabRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    private let dbManager = SonexDBManager.shared

    @State private var selectedType: DiscoverPostType = .crateDrop
    @State private var title = ""
    @State private var description = ""
    @State private var eventStart: Date = Self.defaultStart
    @State private var eventEnd: Date = Self.defaultStart.addingTimeInterval(3 * 3600)
    /// The prefilled copy currently in the fields, so switching type replaces
    /// it but never something the user typed.
    @State private var defaultTitle = ""
    @State private var defaultDescription = ""
    @State private var useCustomLocation = false
    @State private var customLocation: SonexLocation?
    @State private var customAddress = ""
    @State private var isSearchingLocation = false
    /// The address text a search filled in, so filling it doesn't count as
    /// the user editing it (BUG-54).
    @State private var foundAddress: String?
    @State private var selectedCrate: CrateWithCount?
    @State private var selectedRecord: VinylEntry?
    @State private var showingCrateSelection = false
    @State private var showingRecordSelection = false
    @State private var showingSuggestVenue = false
    @State private var lockedType: DiscoverPostType?
    @State private var crateDropLength: CrateDropExpiration = .oneHour
    @State private var scoutingLength: ScoutingExpiration = .threeDays
    @State private var isCreating = false
    @State private var errorMessage: String?
    @State private var userCrates: [CrateWithCount] = []
    @State private var wishlistRecords: [VinylEntry] = []
    /// The user's own records (not the wishlist), for a Special Event's featured record.
    @State private var collectionRecords: [VinylEntry] = []
    @State private var currentUser: SonexUser?
    @State private var hasLoaded = false
    /// Editing a crate drop / scouting post: keep its current end time unless
    /// a new length is picked.
    @State private var keepCurrentEnd = true
    /// Set while `prefill` moves the start time, so the "keep the length"
    /// handler doesn't shift the post's real end time (BUG-56).
    @State private var isPrefilling = false

    private var isEditing: Bool { editing != nil }
    private var userLocation: SonexLocation? { viewModel?.userLocation }

    /// Tomorrow at the next whole hour.
    private static var defaultStart: Date {
        let tomorrow = Date().addingTimeInterval(24 * 3600)
        return Calendar.current.nextDate(after: tomorrow, matching: DateComponents(minute: 0),
                                         matchingPolicy: .nextTime) ?? tomorrow
    }

    enum CrateDropExpiration: String, CaseIterable {
        case oneHour = "1 hour", threeHours = "3 hours", fiveHours = "5 hours"
        var timeInterval: TimeInterval {
            switch self { case .oneHour: 3600; case .threeHours: 10_800; case .fiveHours: 18_000 }
        }
    }

    /// How long a Scouting post stays up (owner, Nov 20: limited time, like a crate drop).
    enum ScoutingExpiration: String, CaseIterable {
        case oneDay = "1 day", threeDays = "3 days", oneWeek = "1 week"
        var timeInterval: TimeInterval {
            switch self { case .oneDay: 86_400; case .threeDays: 3 * 86_400; case .oneWeek: 7 * 86_400 }
        }
    }

    /// Events (DJ set, swap meet, collection sale, Special Event) have a start and end.
    private var isEventType: Bool {
        switch selectedType {
        case .recordSwap, .collectionSale, .djSet, .event: true
        default: false
        }
    }

    private var tint: Color { selectedType.color }
    private var isSignature: Bool { currentUser?.isSignature == true }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                SonexBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if isEditing { editHeader } else { typePicker }
                        preview
                        if selectedType.supportsRecordLinking { recordCard }
                        if selectedType.supportsCrateLinking && !isEventType { crateCard }
                        if isEventType { whenCard }
                        if selectedType.supportsCustomLocation { whereCard } else { privateLocationNote }
                        detailsCard
                        if selectedType.supportsCrateLinking && isEventType { crateCard }
                        if selectedType == .crateDrop || selectedType == .scouting { lengthCard }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 120) // room for the pinned Post button
                }
                .scrollDismissesKeyboard(.interactively)
                postBar
            }
            .navigationTitle(isEditing ? "Edit Post" : "New Post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.sonexMilk)
                }
            }
            .errorAlert($errorMessage)
            .alert("A Sonex Signature post", isPresented: Binding(
                get: { lockedType != nil }, set: { if !$0 { lockedType = nil } })) {
                Button("OK", role: .cancel) { lockedType = nil }
            } message: {
                Text("\(lockedType?.displayName ?? "This type") is part of Sonex Signature. Signature is coming soon; Crate Drops and DJ Sets are free for everyone.")
            }
            .sheet(isPresented: $showingSuggestVenue) {
                SuggestVenueView(startCenter: userLocation.map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                })
            }
            .sheet(isPresented: $showingCrateSelection) {
                CrateSelectionSheet(crates: userCrates, selectedCrate: selectedCrate) { crate in
                    selectedCrate = crate
                    showingCrateSelection = false
                }
            }
            .sheet(isPresented: $showingRecordSelection) {
                RecordSelectionSheet(
                    records: selectedType == .event ? collectionRecords : wishlistRecords,
                    emptyTitle: selectedType == .event ? "No Records" : "No Wishlist Records",
                    emptyMessage: selectedType == .event
                        ? "Add records to your collection to feature one in an event"
                        : "Add records to your wishlist to use them in scouting posts",
                    selectedRecord: selectedRecord
                ) { record in
                    selectedRecord = record
                    showingRecordSelection = false
                    applyDefaultCopy() // "Looking for <title>"
                }
            }
        }
        .task {
            // BUG-57: fill the form from the post right away, before the slow
            // collection load, so that load can never overwrite what the user
            // has already typed; afterwards only the crate / record pickers are
            // matched up.
            if let editing { prefill(from: editing) }
            await loadUserData()
            if let editing { matchSelections(from: editing) } else { setupDefaultValues() }
            hasLoaded = true
        }
        .onChange(of: selectedType) { if !isEditing { setupDefaultValues() } }
        .onChange(of: customAddress) { old, new in
            // Editing the address drops the found pin. BUG-54: the search
            // writing the found address into the field is not an edit.
            if customLocation != nil && new != old && new != foundAddress { customLocation = nil }
        }
        .onChange(of: eventStart) { oldStart, newStart in
            // BUG-56: filling the form isn't the user moving the start.
            if isPrefilling { isPrefilling = false; return }
            // Keep the same length when the start moves.
            let length = max(eventEnd.timeIntervalSince(oldStart), 15 * 60)
            eventEnd = newStart.addingTimeInterval(length)
        }
    }

    // MARK: - 1. Type

    private var shownTypes: [DiscoverPostType] {
        // Everyone sees every type; Signature ones are locked for free users.
        DiscoverPostType.userCreatableTypes
    }

    private func isLocked(_ type: DiscoverPostType) -> Bool {
        !isSignature && !DiscoverPostType.freeUserCreatableTypes.contains(type)
    }

    private var typePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What are you posting?")
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.sonexMilk)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(shownTypes, id: \.self) { type in typeTile(type) }
            }
            Button { showingSuggestVenue = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "storefront")
                        .foregroundStyle(Color.sonexAccent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Suggest a Place").font(.subheadline.weight(.semibold)).foregroundStyle(Color.sonexMilk)
                        Text("A record store, listening space or dancing bar that's missing from the map")
                            .font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6))
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.4))
                }
                .padding(12)
                .background(Color.sonexMilk.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
    }

    /// Editing: the type can't change.
    private var editHeader: some View {
        Label("Editing your \(selectedType.displayName)", systemImage: selectedType.icon)
            .font(.title3.weight(.bold))
            .foregroundStyle(Color.sonexMilk)
            .accessibilityAddTraits(.isHeader)
    }

    private func typeTile(_ type: DiscoverPostType) -> some View {
        let selected = type == selectedType
        let locked = hasLoaded && isLocked(type)
        return Button {
            if locked { lockedType = type } else {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selectedType = type }
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: type.icon)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(selected ? Color.sonexEspresso : type.color)
                        .frame(width: 36, height: 36)
                        .background(selected ? type.color : type.color.opacity(0.15), in: Circle())
                    Spacer()
                    if locked {
                        Label("Signature", systemImage: "lock.fill")
                            .labelStyle(.iconOnly)
                            .font(.caption)
                            .foregroundStyle(Color.sonexWarning)
                    } else if selected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(type.color)
                    }
                }
                Text(type.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sonexMilk)
                Text(type.shortPitch)
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.6))
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? type.color.opacity(0.16) : Color.sonexSurface.opacity(0.7),
                        in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(selected ? type.color : Color.sonexMilk.opacity(0.08), lineWidth: selected ? 2 : 1))
            .opacity(locked ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(type.displayName)\(locked ? ", Signature only" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 2. Preview

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PREVIEW")
                .font(.caption.weight(.bold)).tracking(1.2)
                .foregroundStyle(Color.sonexMilk.opacity(0.5))
            ZStack(alignment: .bottomLeading) {
                previewBackground
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .overlay(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                VStack(alignment: .leading, spacing: 6) {
                    Label(selectedType.displayName.uppercased(), systemImage: selectedType.icon)
                        .font(.caption2.weight(.heavy)).tracking(1)
                        .foregroundStyle(Color.sonexEspresso)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(tint, in: Capsule())
                    Text(title.isEmpty ? "Your title" : title)
                        .font(.system(.title2, design: .serif).weight(.bold))
                        .foregroundStyle(Color.sonexMilk.opacity(title.isEmpty ? 0.5 : 1))
                        .lineLimit(2)
                    Text(previewTiming)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk.opacity(0.8))
                }
                .padding(14)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .animation(.easeInOut(duration: 0.25), value: selectedType)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Preview: \(selectedType.displayName), \(title), \(previewTiming)")
        }
    }

    @ViewBuilder
    private var previewBackground: some View {
        if let cover = selectedRecord?.coverArtUrl {
            CachedAsyncImageView(url: cover) { tint }
                .scaledToFill().blur(radius: 16).overlay(tint.opacity(0.25))
        } else {
            ZStack {
                LinearGradient(colors: [tint, tint.opacity(0.5), Color.sonexEspresso],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
                Image(systemName: selectedType.icon)
                    .font(.system(size: 110, weight: .bold))
                    .foregroundStyle(Color.sonexMilk.opacity(0.12))
                    .rotationEffect(.degrees(-12))
                    .offset(x: 120, y: -10)
                    .accessibilityHidden(true)
            }
        }
    }

    private var previewTiming: String {
        switch selectedType {
        case .crateDrop where isEditing && keepCurrentEnd, .scouting where isEditing && keepCurrentEnd:
            return editing?.timingLabel() ?? ""
        case .crateDrop: return "Up for \(crateDropLength.rawValue) · near you"
        case .scouting: return "Up for \(scoutingLength.rawValue)"
        default: return DiscoverPost.eventDate(eventStart)
        }
    }

    // MARK: - 3. Cards

    private func card<Content: View>(_ title: String, trailing: String? = nil,
                                    @ViewBuilder content: () -> Content) -> some View {
        SonexCard(title: title, tint: tint, trailing: trailing, content: content)
    }

    private var recordCard: some View {
        card(selectedType == .event ? "Featured Record" : "Looking For",
             trailing: selectedType == .event ? "Optional" : nil) {
            if let record = selectedRecord {
                HStack(spacing: 12) {
                    CachedAsyncImageView(url: record.coverArtUrl) {
                        RoundedRectangle(cornerRadius: CoverStyle.cornerRadius).fill(Color.sonexSurfaceElevated)
                    }
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.title).font(.headline).foregroundStyle(Color.sonexMilk).lineLimit(1)
                        Text(record.artist).font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.7)).lineLimit(1)
                    }
                    Spacer()
                    Menu {
                        Button("Change Record") { showingRecordSelection = true }
                        if selectedType == .event {
                            Button("Remove", role: .destructive) { selectedRecord = nil }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Color.sonexMilk.opacity(0.7))
                    }
                    .accessibilityLabel("Record options")
                }
            } else {
                pickButton(selectedType == .event ? "Feature a record from your collection" : "Pick an album from your wishlist",
                           icon: "opticaldisc") { showingRecordSelection = true }
            }
        }
    }

    @ViewBuilder
    private var crateCard: some View {
        if selectedType == .crateDrop {
            // SNX-82: always the For Sale crate.
            card("Your Crate", trailing: (selectedCrate?.recordCount ?? 0) > 0 ? "For Sale" : nil) {
                if let crate = selectedCrate, crate.recordCount > 0 {
                    Label("\(crate.recordCount) listed record\(crate.recordCount == 1 ? "" : "s") go in your drop",
                          systemImage: "square.stack.3d.up.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk)
                    Text("Records you sell later drop off it on their own.")
                        .font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6))
                } else {
                    Text("A Crate Drop shows the records you've listed for sale, and you haven't listed any yet.")
                        .font(.subheadline).foregroundStyle(Color.sonexMilk.opacity(0.8))
                    pickButton("List a record in My Collection", icon: "tag") {
                        dismiss()
                        router.navigate(to: .collection)
                    }
                }
            }
        } else {
            card("Linked Crate", trailing: "Optional") {
                if let crate = selectedCrate {
                    HStack {
                        Label("\(crate.name) · \(crate.recordCount) records", systemImage: "square.stack.3d.up.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.sonexMilk)
                        Spacer()
                        Menu {
                            Button("Change Crate") { showingCrateSelection = true }
                            Button("Remove", role: .destructive) { selectedCrate = nil }
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Color.sonexMilk.opacity(0.7))
                        }
                        .accessibilityLabel("Crate options")
                    }
                } else {
                    pickButton(crateHint, icon: "square.stack.3d.up") { showingCrateSelection = true }
                }
            }
        }
    }

    private var crateHint: String {
        switch selectedType {
        case .recordSwap: "Show what you're bringing to the swap"
        case .scouting: "Show what you can trade (your For Sale crate)"
        case .djSet: "Show what you're spinning"
        default: "Link one of your crates"
        }
    }

    private var whenCard: some View {
        card("When") {
            DatePicker("Starts", selection: $eventStart, in: min(Date(), editing?.startDate ?? Date())...,
                       displayedComponents: [.date, .hourAndMinute])
            Divider().overlay(Color.sonexMilk.opacity(0.1))
            DatePicker("Ends", selection: $eventEnd, in: eventStart.addingTimeInterval(15 * 60)...,
                       displayedComponents: [.date, .hourAndMinute])
        }
        .foregroundStyle(Color.sonexMilk)
        .tint(tint)
    }

    private var whereCard: some View {
        card("Where") {
            Picker("Location", selection: $useCustomLocation) {
                Text(isEditing ? "Keep the place" : "Where I am").tag(false)
                Text(selectedType == .collectionSale ? "Another address" : "Somewhere else").tag(true)
            }
            .pickerStyle(.segmented)

            if selectedType == .recordSwap {
                Label("Meet somewhere public: a record store, café or community space.",
                      systemImage: "exclamationmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(Color.sonexWarning)
            } else if selectedType == .collectionSale {
                // Usually from home: the exact address stays private until the
                // sale starts; before then others see a pin rounded to ~110 m (SNX-27).
                Label("Where's the sale? Usually your home. People only see the exact address once the sale starts; until then the pin is approximate.",
                      systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
            }

            if useCustomLocation {
                HStack(spacing: 8) {
                    TextField("Address or place name", text: $customAddress)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.search)
                        .onSubmit { Task { await searchForLocation() } }
                        .sonexFieldStyle()
                    Button { Task { await searchForLocation() } } label: {
                        Group {
                            if isSearchingLocation { ProgressView().tint(Color.sonexEspresso) }
                            else { Image(systemName: "magnifyingglass").fontWeight(.bold) }
                        }
                        .foregroundStyle(Color.sonexEspresso)
                        .frame(width: 48, height: 48)
                        .background(tint, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(customAddress.isEmpty || isSearchingLocation)
                    .accessibilityLabel("Find address")
                }
                if let location = customLocation {
                    mapPreview(location)
                }
            } else if isEditing {
                Label(editing?.visibleAddress ?? "The place you posted it", systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.75))
            } else {
                Label(userLocation == nil ? "Turn on Location to post where you are." : "Pinned at your current location.",
                      systemImage: userLocation == nil ? "location.slash" : "location.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.sonexMilk.opacity(0.75))
            }
        }
    }

    /// Crate drops and scouting: always where you are, and others only see an
    /// approximate pin (SNX-27). Collection sales pick a place (VIS-21 round).
    private var privateLocationNote: some View {
        Label(isEditing ? "Stays where you posted it. Others see an approximate pin, never your exact spot."
                        : "Posted where you are now. Others see an approximate pin, never your exact spot.",
              systemImage: "lock.shield")
            .font(.footnote)
            .foregroundStyle(Color.sonexMilk.opacity(0.65))
            .padding(.horizontal, 4)
    }

    private func mapPreview(_ location: SonexLocation) -> some View {
        let coordinate = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
        return Map(initialPosition: .region(MKCoordinateRegion(
            center: coordinate, span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)))) {
            Marker(title.isEmpty ? selectedType.displayName : title, systemImage: selectedType.icon, coordinate: coordinate)
                .tint(tint)
        }
        .id("\(location.latitude),\(location.longitude)")
        .frame(height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .allowsHitTesting(false)
        .accessibilityLabel("Map of \(customAddress)")
    }

    private var detailsCard: some View {
        card("Details") {
            TextField("Title", text: $title, prompt: Text("Give it a title"))
                .font(.headline)
                .sonexFieldStyle()
            TextField("Description", text: $description, prompt: Text("What should people know?"), axis: .vertical)
                .lineLimit(3...6)
                .textInputAutocapitalization(.sentences)
                .sonexFieldStyle()
            if !title.isEmpty && title == defaultTitle {
                Text("We filled this in for you. Make it yours.")
                    .font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.5))
            }
        }
    }

    private var lengthCard: some View {
        card(isEditing ? "Stays up" : "Stays up for") {
            if isEditing {
                Toggle(isOn: $keepCurrentEnd) {
                    Text(editing?.endDate.map { $0 > Date() ? "Keep: ends \($0.formatted(.relative(presentation: .named)))" : "Keep: already ended" } ?? "Keep the current end")
                        .font(.subheadline)
                        .foregroundStyle(Color.sonexMilk)
                }
                .tint(tint)
            }
            if !isEditing || !keepCurrentEnd {
                if isEditing {
                    Text("New length, from now:").font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6))
                }
                if selectedType == .crateDrop {
                    chips(CrateDropExpiration.allCases, selection: $crateDropLength)
                } else {
                    chips(ScoutingExpiration.allCases, selection: $scoutingLength)
                }
            }
            Text("Then it comes off the map on its own.")
                .font(.caption).foregroundStyle(Color.sonexMilk.opacity(0.6))
        }
    }

    private func chips<T: RawRepresentable & Hashable>(_ options: [T], selection: Binding<T>) -> some View
    where T.RawValue == String {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { option in
                let on = selection.wrappedValue == option
                Button { selection.wrappedValue = option } label: {
                    Text(option.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(on ? Color.sonexEspresso : Color.sonexMilk)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(on ? AnyShapeStyle(tint) : AnyShapeStyle(Color.sonexMilk.opacity(0.08)), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func pickButton(_ text: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(text, systemImage: icon).font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right").font(.caption)
            }
            .foregroundStyle(tint)
            .padding(14)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 4. Post

    /// What's still needed before posting, or nil when the post is ready.
    private var missing: String? {
        switch selectedType {
        case .crateDrop:
            return (selectedCrate?.recordCount ?? 0) > 0 ? nil : "List a record for sale first"
        case .scouting:
            return selectedRecord == nil ? "Pick the album you're looking for" : nil
        case .recordSwap, .collectionSale, .djSet, .event:
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Add a title" }
            if eventEnd <= eventStart { return "End after it starts" }
            if useCustomLocation && customLocation == nil {
                return isEditing ? "Find the address, or keep the place" : "Find the address, or use where you are"
            }
            return nil
        case .recordStore, .dancingBar, .listeningSpace:
            return "This type can't be posted"
        }
    }

    private var postBar: some View {
        VStack(spacing: 6) {
            if let missing, hasLoaded {
                Label(missing, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(Color.sonexMilk.opacity(0.7))
            }
            Button { Task { if isEditing { await saveEdits() } else { await createPost() } } } label: {
                HStack(spacing: 8) {
                    if isCreating { ProgressView().tint(Color.sonexEspresso) }
                    Text(isCreating ? (isEditing ? "Saving…" : "Posting…") : (isEditing ? "Save Changes" : "Post to Discover"))
                }
                .font(.headline)
                .foregroundStyle(Color.sonexEspresso)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.sonexNeon.opacity(missing == nil ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 16))
            }
            .disabled(missing != nil || isCreating)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
    }

    // MARK: - Data

    private func loadUserData() async {
        do {
            let crates = try await dbManager.fetchCratesWithCounts()
            let user = try await dbManager.fetchCurrentUser()
            var wishlist: [VinylEntry] = []
            if let crate = crates.first(where: { $0.name.lowercased() == "wishlist" }) {
                wishlist = try await dbManager.fetchVinylEntries(inCrate: crate.id)
            }
            // Owned records (every crate but the wishlist) for Special Events.
            var owned: [VinylEntry] = []
            var seen = Set<String>()
            for crate in crates where crate.name.lowercased() != "wishlist" {
                for entry in (try? await dbManager.fetchVinylEntries(inCrate: crate.id)) ?? []
                where seen.insert(entry.id).inserted {
                    owned.append(entry)
                }
            }
            owned.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            userCrates = crates
            currentUser = user
            wishlistRecords = wishlist
            collectionRecords = owned
        } catch {
            print("Failed to load user data: \(error)")
        }
    }

    // MARK: - Editing (VIS-25)

    /// Fills the form from the post being edited.
    private func prefill(from post: DiscoverPost) {
        selectedType = post.type
        title = post.title ?? ""
        description = post.description ?? ""
        defaultTitle = ""
        defaultDescription = ""
        if let start = post.startDate, start != eventStart {
            isPrefilling = true
            eventStart = start
        }
        if let end = post.endDate { eventEnd = end }
        useCustomLocation = false
        customAddress = ""
        customLocation = nil
        keepCurrentEnd = true
    }

    /// After the collection loads: select the post's crate and record, unless
    /// the user already picked something else.
    private func matchSelections(from post: DiscoverPost) {
        if selectedCrate == nil {
            let crateId = post.crateId ?? post.metadataCrateId
            selectedCrate = userCrates.first { $0.id == crateId }
        }
        if selectedRecord == nil, let recordId = post.recordId {
            selectedRecord = (collectionRecords + wishlistRecords).first { $0.id == recordId }
        }
    }

    /// Saves only what the form can change. The place is sent only when a new
    /// address was found, so the server's privacy trigger (SNX-27) keeps the
    /// exact location of private types where it is otherwise.
    private func saveEdits() async {
        guard let post = editing, missing == nil else { return }
        isCreating = true
        defer { isCreating = false }
        do {
            var changes: [String: AnyJSON] = [:]
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
            changes["title"] = trimmedTitle.isEmpty ? .null : .string(trimmedTitle)
            changes["description"] = trimmedDescription.isEmpty ? .null : .string(trimmedDescription)

            let iso = ISO8601DateFormatter()
            switch selectedType {
            case .crateDrop where !keepCurrentEnd:
                changes["expires_at"] = .string(iso.string(from: Date().addingTimeInterval(crateDropLength.timeInterval)))
            case .scouting where !keepCurrentEnd:
                changes["expires_at"] = .string(iso.string(from: Date().addingTimeInterval(scoutingLength.timeInterval)))
            case .crateDrop, .scouting:
                break
            default:
                changes["starts_at"] = .string(iso.string(from: eventStart))
                changes["expires_at"] = .string(iso.string(from: eventEnd))
            }

            if selectedType.supportsCustomLocation, useCustomLocation, let place = customLocation {
                changes["latitude"] = .double(place.latitude)
                changes["longitude"] = .double(place.longitude)
                changes["address"] = customAddress.isEmpty ? .null : .string(customAddress)
            }

            if selectedType.supportsCrateLinking {
                changes["crate_id"] = selectedCrate.map { .string($0.id) } ?? .null
                // Keep the rest of the metadata; only the linked crate changes.
                var metadata = try post.metadataJSON()
                if let crate = selectedCrate { metadata["crate_id"] = .string(crate.id) } else { metadata["crate_id"] = nil }
                changes["metadata"] = .object(metadata)
            }
            if selectedType.supportsRecordLinking {
                changes["record_id"] = selectedRecord.map { .string($0.id) } ?? .null
            }

            try await dbManager.updateDiscoverPost(post.id, changes: changes)
            onSaved?()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func setupDefaultValues() {
        // The For Sale crate is the default for crate drops and scouting only.
        let forSale = userCrates.first(where: { $0.name == "For Sale" })
        switch selectedType {
        case .crateDrop, .scouting:
            if selectedCrate == nil { selectedCrate = forSale }
        default:
            if selectedCrate?.id == forSale?.id { selectedCrate = nil }
        }
        if selectedType == .crateDrop { selectedCrate = forSale }
        if selectedType == .scouting || selectedType == .event { selectedRecord = nil }
        if !selectedType.supportsCustomLocation { useCustomLocation = false }
        applyDefaultCopy()
    }

    /// Prefilled title / description for each post type (owner, Nov 20). Only
    /// replaces text that is empty or still the previous default.
    private func applyDefaultCopy() {
        let name = currentUser.map { $0.displayName ?? $0.username } ?? "My"
        let possessive = currentUser == nil ? "My" : "\(name)'s"
        let copy: (title: String, description: String)
        switch selectedType {
        case .crateDrop:
            copy = ("\(possessive) Crate Drop", "Fresh crate of records up for grabs nearby. Come dig through what I'm selling!")
        case .scouting:
            copy = (selectedRecord.map { "Looking for \($0.title)" } ?? "On the hunt",
                    "Got a copy? Send me an offer. I can trade from my For Sale crate.")
        case .recordSwap:
            copy = ("\(possessive) Record Swap", "Bring some, swap some. All genres welcome.")
        case .collectionSale:
            copy = ("\(possessive) Collection Sale", "Downsizing my collection. Everything's tagged and priced.")
        case .djSet:
            copy = ("\(name) Live", "Spinning vinyl all night. Come through!")
        case .event:
            copy = ("\(possessive) Special Event", "Listening party, release or pop-up. RSVP so I know you're coming.")
        case .recordStore, .listeningSpace, .dancingBar:
            copy = ("", "")
        }
        if title.isEmpty || title == defaultTitle { title = copy.title }
        if description.isEmpty || description == defaultDescription { description = copy.description }
        defaultTitle = copy.title
        defaultDescription = copy.description
    }

    private func searchForLocation() async {
        let query = customAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearchingLocation = true
        defer { isSearchingLocation = false }
        do {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            if let here = userLocation {
                request.region = MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: here.latitude, longitude: here.longitude),
                    latitudinalMeters: 50_000, longitudinalMeters: 50_000)
            }
            guard let item = try await MKLocalSearch(request: request).start().mapItems.first else {
                errorMessage = "Nothing found for \"\(query)\". Try a fuller address."
                return
            }
            let coordinate = item.location.coordinate
            let found = [item.name, item.address?.shortAddress].compactMap { $0 }.joined(separator: ", ")
            if !found.isEmpty {
                foundAddress = found
                customAddress = found
            }
            customLocation = SonexLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        } catch {
            errorMessage = "Couldn't find that place: \(error.localizedDescription)"
        }
    }

    private func createPost() async {
        guard missing == nil else { return }
        isCreating = true
        defer { isCreating = false }
        do {
            let location: SonexLocation
            let address: String?
            if useCustomLocation, let custom = customLocation {
                location = custom
                address = customAddress.isEmpty ? nil : customAddress
            } else {
                guard let here = userLocation else { throw DiscoverError.locationRequired }
                location = here
                address = nil
            }

            // Events: shown until they end, with their start time.
            // Crate drops / scouting: a limited lifetime from now.
            let expiresAt: Date?
            let startsAt: Date?
            switch selectedType {
            case .crateDrop:
                expiresAt = Date().addingTimeInterval(crateDropLength.timeInterval); startsAt = nil
            case .scouting:
                expiresAt = Date().addingTimeInterval(scoutingLength.timeInterval); startsAt = nil
            default:
                expiresAt = eventEnd; startsAt = eventStart
            }

            var metadata: [String: SonexShared.AnyCodable]?
            if let crate = selectedCrate { metadata = ["crate_id": SonexShared.AnyCodable(crate.id)] }
            let recordId = selectedType.supportsRecordLinking ? selectedRecord?.id : nil
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)

            guard let viewModel else { return }
            try await viewModel.createDiscoverPost(
                type: selectedType,
                title: trimmedTitle.isEmpty ? nil : trimmedTitle,
                description: trimmedDescription.isEmpty ? nil : trimmedDescription,
                expiresAt: expiresAt,
                startsAt: startsAt,
                location: location,
                address: address,
                metadata: metadata,
                recordId: recordId
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension DiscoverPostType {
    /// One line for the type tiles.
    var shortPitch: String {
        switch self {
        case .crateDrop: "Your For Sale records, near you for a few hours"
        case .djSet: "Tell people where you're spinning"
        case .recordSwap: "Host a meetup to trade records"
        case .collectionSale: "Sell off part of your collection, from home"
        case .scouting: "Hunting for an album on your wishlist"
        case .event: "Listening party, release or pop-up"
        case .recordStore, .listeningSpace, .dancingBar: description
        }
    }
}

extension DiscoverPost {
    /// `metadata.crate_id` (`AnyCodable.value` is internal to SonexShared).
    var metadataCrateId: String? {
        guard let raw = metadata?["crate_id"] else { return nil }
        return Mirror(reflecting: raw).children.first { $0.label == "value" }?.value as? String
    }

    /// The metadata as JSON, to edit and send back.
    func metadataJSON() throws -> [String: AnyJSON] {
        guard let metadata else { return [:] }
        let data = try JSONEncoder().encode(metadata)
        return try JSONDecoder().decode([String: AnyJSON].self, from: data)
    }
}
