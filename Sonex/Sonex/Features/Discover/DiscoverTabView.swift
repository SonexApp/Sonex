//
//  DiscoverTabView.swift
//  Sonex
//
//  Created by Ricardo Payares on 3/31/26.
//
//  This file implements the Discover feature with MapKit integration,
//  location services, and discover posts functionality.
//
//  Features:
//  - MapKit integration with user location display
//  - Location permission handling and requests
//  - Discover posts display as interactive map annotations
//  - Floating add button for creating new posts
//  - Post type selection: Crate Drop, Event, DJ Set, Signing, Swap
//  - Location-based post filtering with 10km radius
//  - Address resolution using reverse geocoding
//  - Post expiration handling and display
//  - Interactive post detail sheets
//  - Background fetch from discover_posts table
//

import SwiftUI
import MapKit
import CoreLocation
import Combine
import SonexShared
import Supabase

// MARK: - Location Model
// Using SonexLocation from SonexShared (which is PostGISPoint)
typealias SonexLocation = SonexShared.SonexLocation

// MARK: - Discover Post Type Extensions
extension DiscoverPostType {
    
    /// Returns the types available for user creation
    static var userCreatableTypes: [DiscoverPostType] {
        return [.crateDrop, .recordSwap, .collectionSale, .scouting, .djSet]
    }
    
    /// Returns the types available for free users
    static var freeUserCreatableTypes: [DiscoverPostType] {
        return [.crateDrop, .djSet] // DJ Sets are free (owner, Nov 20, BUG-36)
    }
    
    /// Returns the types available for signature users only
    static var signatureUserOnlyTypes: [DiscoverPostType] {
        return [.recordSwap, .collectionSale, .scouting]
    }
    
    /// Returns whether this type supports RSVP functionality
    var supportsRSVP: Bool {
        switch self {
        case .recordSwap, .collectionSale, .djSet, .event:
            return true
        case .crateDrop, .scouting, .recordStore, .listeningSpace, .dancingBar:
            return false
        }
    }
    
    /// Returns whether this type supports custom location (different from user location)
    var supportsCustomLocation: Bool {
        switch self {
        case .recordSwap, .djSet, .event:
            return true
        case .crateDrop, .collectionSale, .scouting, .recordStore, .listeningSpace, .dancingBar:
            return false
        }
    }
    
    /// Returns whether this type supports crate linking
    var supportsCrateLinking: Bool {
        switch self {
        case .crateDrop, .recordSwap, .scouting, .djSet:
            return true
        case .collectionSale, .recordStore, .listeningSpace, .dancingBar, .event:
            return false
        }
    }
    
    /// Returns whether this type supports record linking
    var supportsRecordLinking: Bool {
        switch self {
        case .scouting:
            return true
        case .crateDrop, .recordSwap, .collectionSale, .djSet, .recordStore, .listeningSpace, .dancingBar, .event:
            return false
        }
    }
    
    /// Returns whether this type should have a hidden address until conditions are met
    var hasHiddenAddress: Bool {
        switch self {
        case .crateDrop, .collectionSale, .scouting:
            return true
        case .recordSwap, .djSet, .recordStore, .listeningSpace, .dancingBar, .event:
            return false
        }
    }
    
    /// Returns whether this post type should show author information
    var showsAuthor: Bool { !isPermanentVenue }
    
    /// Returns whether RSVPs need approval for this type
    var requiresRSVPApproval: Bool {
        switch self {
        case .crateDrop, .collectionSale, .scouting:
            return true
        case .recordSwap, .djSet, .recordStore, .listeningSpace, .dancingBar, .event:
            return false
        }
    }
}

// MARK: - Discover View Model
@MainActor
@Observable
class DiscoverViewModel: NSObject, CLLocationManagerDelegate {
    private let locationManager = CLLocationManager()
    private let dbManager = SonexDBManager.shared
    
    var userLocation: SonexLocation?
    var currentUser: SonexUser?
    var discoverPosts: [DiscoverPost] = []
    var showingLocationAlert = false
    var isLoadingPosts = false
    
    // Filter options for signature users
    var selectedPostTypes: Set<DiscoverPostType> = Set(DiscoverPostType.allCases)
    var showingTypeFilter = false
    /// Radius drawn on the map for free users. The server enforces the real
    /// limits (`nearby_discover_posts`: 10 km / 50 posts free, 50 km / 150 Signature).
    var maxSearchRadius: Double {
        currentUser?.isSignature == true ? 50000 : 10000
    }

    // MARK: Map area (SNX-66)
    /// Where the current posts were loaded around.
    private(set) var loadedCenter: SonexLocation?
    /// Center of the visible map, updated when the user stops moving it.
    var mapCenter: CLLocationCoordinate2D?
    /// Once the user pans or zooms, location updates stop re-centering the map.
    var userHasMovedMap = false

    /// Signature users can reload posts for wherever the map now is, once it's
    /// moved meaningfully (≥ 1.5 km) from the area already loaded.
    var canReloadAtMapCenter: Bool {
        guard currentUser?.isSignature == true, !isLoadingPosts,
              let mapCenter, let loadedCenter else { return false }
        let moved = CLLocation(latitude: mapCenter.latitude, longitude: mapCenter.longitude)
            .distance(from: CLLocation(latitude: loadedCenter.latitude, longitude: loadedCenter.longitude))
        return moved >= 1500
    }
    
    // UI State
    var showingUpgradePrompt = false
    
    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 100 // Update every 100 meters
    }
    
    func requestLocationPermission() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            showingLocationAlert = true
        case .authorizedWhenInUse, .authorizedAlways:
            locationManager.startUpdatingLocation()
        @unknown default:
            showingLocationAlert = true
        }
    }
    
    func loadCurrentUser() async {
        do {
            currentUser = try await dbManager.fetchCurrentUser()
            print("👤 [DiscoverViewModel] Loaded current user - Signature: \(currentUser?.isSignature ?? false)")
        } catch {
            print("❌ [DiscoverViewModel] Failed to load current user: \(error)")
        }
    }
    
    /// Loads the posts nearest `location` (default: the area already loaded, or
    /// the user's location). Nothing loads until a location is known.
    func loadDiscoverPosts(near location: SonexLocation? = nil) async {
        guard let center = location ?? loadedCenter ?? userLocation else { return }
        isLoadingPosts = true
        defer { isLoadingPosts = false }

        // Type filter only when narrowed (the server ignores it for free users).
        let narrowed = selectedPostTypes.count < DiscoverPostType.allCases.count
        do {
            discoverPosts = try await dbManager.fetchDiscoverPosts(
                near: center,
                types: narrowed ? Array(selectedPostTypes) : nil)
            loadedCenter = center
        } catch {
            print("❌ [DiscoverViewModel] Failed to load discover posts: \(error.localizedDescription)")
        }
    }

    /// Signature: load the posts nearest the map's current center.
    func reloadAtMapCenter() async {
        guard let mapCenter else { return }
        await loadDiscoverPosts(near: SonexLocation(latitude: mapCenter.latitude, longitude: mapCenter.longitude))
    }

    /// Re-fetches the area already loaded (keeps a Signature user's chosen area).
    func refreshDiscoverPosts() async {
        await loadDiscoverPosts()
    }

    /// Live updates (SNX-22): the server broadcasts only {id, type, op} when any
    /// post changes; the area is re-fetched through `nearby_discover_posts`, so
    /// the location and block rules still apply. Bursts are coalesced.
    func listenForPostChanges() async {
        let channel = dbManager.discoverPostsChannel()
        let changes = channel.broadcastStream(event: "changed")
        do {
            try await channel.subscribeWithError()
        } catch {
            print("⚠️ [DiscoverViewModel] Live post updates unavailable: \(error)")
            return
        }
        var pendingRefresh: Task<Void, Never>?
        for await _ in changes {
            pendingRefresh?.cancel()
            pendingRefresh = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await refreshDiscoverPosts()
            }
        }
        pendingRefresh?.cancel()
        // Remove, not just unsubscribe: the client caches channels by topic, and
        // re-joining the cached one after sign-out / sign-in stopped delivering
        // events (simulator, Nov 20).
        await dbManager.supabase.removeChannel(channel)
    }
    
    func createDiscoverPost(
        type: DiscoverPostType,
        title: String?,
        description: String?,
        expiresAt: Date?,
        startsAt: Date? = nil,
        location: SonexLocation? = nil,
        address: String? = nil,
        metadata: [String: SonexShared.AnyCodable]? = nil,
        recordId: String? = nil
    ) async throws {
        let postLocation = location ?? userLocation
        guard let postLocation = postLocation else {
            throw DiscoverError.locationRequired
        }
        
        // Use the address the user typed; otherwise look one up (BUG-18).
        let resolvedAddress: String?
        if let address, !address.isEmpty {
            resolvedAddress = address
        } else {
            resolvedAddress = await reverseGeocode(location: postLocation)
        }
        
        let post = try await dbManager.createDiscoverPost(
            type: type,
            title: title,
            description: description,
            location: postLocation,
            address: resolvedAddress,
            metadata: metadata,
            expiresAt: expiresAt,
            startsAt: startsAt,
            recordId: recordId
        )
        
        // If this is an RSVP-enabled event and the user is creating it, 
        // automatically RSVP them as "going"
        if type.supportsRSVP {
            try await dbManager.createRSVP(eventId: post.id, status: .going)
        }
        
        // Automatically refresh posts after creation
        await refreshDiscoverPosts()
    }
    
    func updateTypeFilter(_ types: Set<DiscoverPostType>) {
        selectedPostTypes = types
        Task { await refreshDiscoverPosts() }
    }
    
    func resetTypeFilter() {
        selectedPostTypes = Set(DiscoverPostType.allCases)
        Task { await refreshDiscoverPosts() }
    }
    
    // MARK: - Expiration Filtering
    
    /// Returns true when a post should be hidden because it has expired.
    /// Permanent post types (record stores, bars, etc.) are never considered expired.
    func isExpired(_ post: DiscoverPost) -> Bool {
        // Permanent venues don't expire.
        if post.type.isPermanentVenue { return false }
        
        return post.isExpired()
    }
    
    /// Posts that are active, not expired, and match the current type filter.
    var filteredDiscoverPosts: [DiscoverPost] {
        discoverPosts.filter { post in
            !isExpired(post) && selectedPostTypes.contains(post.type)
        }
    }
    
    private func reverseGeocode(location: SonexLocation) async -> String? {
        let clLocation = CLLocation(latitude: location.latitude, longitude: location.longitude)
        
        guard let request = MKReverseGeocodingRequest(location: clLocation) else {
            print("Failed to create reverse geocoding request")
            return nil
        }
        
        do {
            let mapItems = try await request.mapItems
            guard let mapItem = mapItems.first else { return nil }
            
            var addressComponents: [String] = []
            
            // Use MKMapItem's placemark for address information
            let placemark = mapItem.placemark
            
            if let name = placemark.name {
                addressComponents.append(name)
            }
            if let thoroughfare = placemark.thoroughfare {
                addressComponents.append(thoroughfare)
            }
            if let locality = placemark.locality {
                addressComponents.append(locality)
            }
            if let administrativeArea = placemark.administrativeArea {
                addressComponents.append(administrativeArea)
            }
            
            return addressComponents.joined(separator: ", ")
        } catch {
            print("Reverse geocoding failed: \(error)")
            return nil
        }
    }
    
    // MARK: - CLLocationManagerDelegate
    
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        
        let newLocation = SonexLocation(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude
        )
        
        // Only update if location has changed significantly (avoid unnecessary updates)
        if let currentLocation = userLocation {
            let distance = sqrt(pow(currentLocation.latitude - newLocation.latitude, 2) + 
                              pow(currentLocation.longitude - newLocation.longitude, 2))
            // Update if more than ~100m change (rough approximation)
            if distance > 0.001 {
                print("📍 [DiscoverViewModel] Location updated: \(newLocation.latitude), \(newLocation.longitude)")
                userLocation = newLocation
            }
        } else {
            print("📍 [DiscoverViewModel] Initial location set: \(newLocation.latitude), \(newLocation.longitude)")
            userLocation = newLocation
        }
    }
    
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("Location manager failed with error: \(error)")
    }
    
    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            locationManager.startUpdatingLocation()
        case .denied, .restricted:
            showingLocationAlert = true
        default:
            break
        }
    }
}

// MARK: - Discover Post Marker View
struct DiscoverPostMarker: View {
    let post: DiscoverPost
    @State private var showingDetail = false
    
    var body: some View {
        Button(action: {
            showingDetail = true
        }) {
            ZStack {
                Circle()
                    .fill(post.type.color.gradient)
                    .frame(width: 36, height: 36)
                    .overlay(
                        Circle()
                            .stroke(Color.sonexMilk.opacity(0.9), lineWidth: 2)
                    )
                    .shadow(color: .black.opacity(0.2), radius: 4, x: 0, y: 2)
                
                Image(systemName: post.type.icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Color.sonexMilk)
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingDetail) {
            DiscoverPostDetailView(post: post)
        }
    }
}

// MARK: - Discover Post Detail View
struct DiscoverPostDetailView: View {
    let post: DiscoverPost
    @Environment(\.dismiss) private var dismiss
    @State private var dbManager = SonexDBManager.shared
    @State private var userRSVP: EventRSVP?
    @State private var rsvpCount = 0
    @State private var goingCount = 0
    @State private var isLoadingRSVP = false
    @State private var linkedCrate: CrateWithCount?
    @State private var linkedRecord: VinylEntry?
    @State private var showingCrateView = false
    @State private var showingRecordView = false
    @State private var showingRSVPSheet = false
    @State private var hasReportedClosed = false
    @State private var showingReportClosedConfirm = false
    @State private var isReportingClosed = false
    @State private var actionError: String?
    @State private var viewerId: String?
    @State private var showingReport = false
    @State private var authorName: String?
    @State private var showingDeleteConfirm = false
    @State private var isDeleting = false

    /// Other people's posts can be reported (SNX-29).
    private var canReport: Bool {
        guard let viewerId else { return false }
        return post.authorId != viewerId
    }

    /// The signed-in user wrote this post: they can delete it, and they see
    /// its expiry (owner, Nov 20).
    private var isAuthor: Bool {
        guard let viewerId, let authorId = post.authorId else { return false }
        return authorId == viewerId
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header
                    headerSection
                    
                    // Description
                    if let description = post.description {
                        descriptionSection(description)
                    }
                    
                    // Location info
                    if post.address != nil || post.latitude != nil {
                        locationSection
                    }

                    // Website / report closed (permanent venues)
                    if post.type.isPermanentVenue {
                        venueSection
                    }
                    
                    // Crate preview (if linked)
                    if post.type.supportsCrateLinking {
                        cratePreviewSection
                    }
                    
                    // Record preview (if linked)
                    if post.type.supportsRecordLinking {
                        recordPreviewSection
                    }
                    
                    // RSVP section (for event types)
                    if post.type.supportsRSVP {
                        rsvpSection
                    }
                    
                    // Expiration info
                    expirationSection
                    
                    Spacer(minLength: 24)
                }
                .padding()
            }
            .background(Color.sonexBackground)
            .navigationTitle("Discover Post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
                if canReport || isAuthor {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            if isAuthor {
                                Button(role: .destructive) { showingDeleteConfirm = true } label: {
                                    Label("Delete Post", systemImage: "trash")
                                }
                            } else {
                                Button { showingReport = true } label: {
                                    Label("Report Post", systemImage: "exclamationmark.bubble")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("More options")
                        .disabled(isDeleting)
                    }
                }
            }
            .sheet(isPresented: $showingReport) {
                ReportSheet(target: .post, targetId: post.id, subject: post.title ?? post.type.displayName)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .confirmationDialog("Delete this post?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
            Button("Delete Post", role: .destructive) {
                Task { await deletePost() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It's removed from the map and your profile.")
        }
        .task {
            viewerId = try? await dbManager.getCurrentSonexUserId()
            if post.type.showsAuthor, let authorId = post.authorId,
               let author = try? await dbManager.fetchUserById(authorId) {
                authorName = author.displayName ?? author.username
            }
            await loadPostDetails()
            if post.type.isPermanentVenue {
                hasReportedClosed = await dbManager.hasReportedVenueClosed(postId: post.id)
            }
        }
        .confirmationDialog(
            "Report \(post.title ?? "this place") as permanently closed?",
            isPresented: $showingReportClosedConfirm,
            titleVisibility: .visible
        ) {
            Button("Report Closed", role: .destructive) {
                Task { await reportClosed() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The Sonex team will check and remove it from the map if it has closed.")
        }
        .errorAlert($actionError)
        .sheet(isPresented: $showingRSVPSheet) {
            RSVPView(
                post: post,
                currentRSVP: userRSVP,
                onRSVPUpdate: { newRSVP in
                    userRSVP = newRSVP
                    Task { await loadRSVPCount() }
                }
            )
        }
        .sheet(isPresented: $showingCrateView) {
            if let crate = linkedCrate {
                PublicCrateView(crate: makeCrate(from: crate))
            }
        }
        .sheet(isPresented: $showingRecordView) {
            if let record = linkedRecord {
                RecordDetailView(record: record)
            }
        }
    }
    
    private var headerSection: some View {
        HStack(alignment: .top, spacing: 16) {
            // Icon
            Circle()
                .fill(post.type.color.gradient)
                .frame(width: 60, height: 60)
                .overlay(
                    Image(systemName: post.type.icon)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(Color.sonexMilk)
                )
                .shadow(color: .black.opacity(0.2), radius: 4, x: 0, y: 2)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(post.title ?? post.type.displayName)
                    .font(.title2)
                    .fontWeight(.bold)
                
                Text(post.type.displayName)
                    .font(.subheadline)
                    .foregroundColor(Color.sonexTextSecondary)
                
                if post.type.showsAuthor, let authorName {
                    NavigationLink(destination: UserDetailsView(userId: post.authorId ?? "")) {
                        HStack(spacing: 4) {
                            Text("by \(authorName)")
                                .font(.caption)
                                .foregroundColor(Color.sonexTextSecondary)
                            
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundColor(Color.sonexTextSecondary.opacity(0.6))
                        }
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            
            Spacer()
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
    
    private func descriptionSection(_ description: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Description")
                .font(.headline)
            Text(description)
                .font(.body)
                .foregroundColor(Color.sonexTextSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
    
    /// The address the viewer may see, or nil while it's private. The server
    /// decides (SNX-27): private types only include it for the author, and for
    /// a collection sale once it starts. The same rule gates "Open in Maps".
    private var visibleAddress: String? { post.visibleAddress }

    private var hiddenAddressNote: String {
        post.type == .collectionSale
            ? "Address will be revealed when event starts"
            : "Address hidden for privacy"
    }

    /// Location is only openable when it's visible.
    private var canOpenInMaps: Bool {
        !post.type.hasHiddenAddress || post.privateLocation != nil
    }

    private var locationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Location")
                .font(.headline)

            if let address = visibleAddress {
                Label(address, systemImage: "location")
                    .font(.subheadline)
                    .foregroundColor(Color.sonexTextSecondary)
                    .textSelection(.enabled)
            } else if post.type.hasHiddenAddress {
                Label(hiddenAddressNote, systemImage: "location")
                    .font(.subheadline)
                    .foregroundColor(Color.sonexTextSecondary)
            }

            if canOpenInMaps {
                Button {
                    openInMaps()
                } label: {
                    Label("Open in Maps", systemImage: "map")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var venueSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let website = post.websiteURL {
                Link(destination: website) {
                    Label(website.host() ?? website.absoluteString, systemImage: "safari")
                        .font(.subheadline.weight(.semibold))
                }
            }

            if hasReportedClosed {
                Label("You reported this place as closed. Thanks!", systemImage: "checkmark.circle")
                    .font(.footnote)
                    .foregroundColor(Color.sonexTextSecondary)
            } else {
                Button(role: .destructive) {
                    showingReportClosedConfirm = true
                } label: {
                    Label(isReportingClosed ? "Reporting…" : "Report permanently closed",
                          systemImage: "exclamationmark.bubble")
                        .font(.footnote)
                }
                .disabled(isReportingClosed)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    /// Opens the post in Apple Maps: at its coordinate when known (most
    /// accurate), otherwise by searching the address.
    private func openInMaps() {
        let name = post.title ?? post.type.displayName
        if let lat = post.visibleLatitude, let lng = post.visibleLongitude {
            let item = MKMapItem(location: CLLocation(latitude: lat, longitude: lng), address: nil)
            item.name = name
            item.openInMaps()
        } else if let address = visibleAddress {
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
    
    @ViewBuilder
    private var recordPreviewSection: some View {
        if let recordId = post.recordId {
            VStack(alignment: .leading, spacing: 16) {
                Text("Looking For")
                    .font(.headline)
                
                if let record = linkedRecord {
                    RecordPreviewCard(record: record) {
                        showingRecordView = true
                    }
                } else {
                    // Loading state
                    VStack(spacing: 16) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle())
                            .scaleEffect(0.8)
                        Text("Loading record...")
                            .font(.caption)
                            .foregroundColor(Color.sonexTextSecondary)
                    }
                    .frame(height: 80)
                    .frame(maxWidth: .infinity)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .task {
                await loadLinkedRecord(recordId: recordId)
            }
        }
    }
    
    @ViewBuilder
    private var cratePreviewSection: some View {
        if let crateId = getCrateIdFromMetadata() {
            VStack(alignment: .leading, spacing: 16) {
                Text("Linked Crate")
                    .font(.headline)
                
                if let crate = linkedCrate {
                    CratePreviewCard(crate: crate) {
                        showingCrateView = true
                    }
                } else {
                    // Loading state
                    VStack(spacing: 16) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle())
                            .scaleEffect(0.8)
                        Text("Loading crate...")
                            .font(.caption)
                            .foregroundColor(Color.sonexTextSecondary)
                    }
                    .frame(height: 80)
                    .frame(maxWidth: .infinity)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .task {
                await loadLinkedCrate(crateId: crateId)
            }
        }
    }
    
    @ViewBuilder
    private var rsvpSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("RSVP")
                    .font(.headline)
                
                Spacer()
                
                if rsvpCount > 0 {
                    // Going and interested counted separately (BUG-38).
                    Text(rsvpSummary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.sonexTextSecondary.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .font(.caption)
                        .fontWeight(.medium)
                }
            }
            
            Button {
                showingRSVPSheet = true
            } label: {
                HStack(spacing: 8) {
                    if let rsvp = userRSVP {
                        Image(systemName: rsvp.status.icon)
                        Text(rsvp.status.displayName)
                    } else {
                        Image(systemName: "plus.circle")
                        Text("RSVP to Event")
                    }
                }
                .font(.body)
                .fontWeight(.medium)
                .foregroundColor(Color.sonexMilk)
                .frame(maxWidth: .infinity)
                .padding()
                .background(userRSVP?.status.color ?? Color.sonexAccent)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isLoadingRSVP)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
    
    /// Events: start and end, for everyone. Crate drops / scouting: when it
    /// comes down, for the author only (owner, Nov 20).
    @ViewBuilder
    private var expirationSection: some View {
        if let start = post.startDate {
            VStack(alignment: .leading, spacing: 8) {
                Text("When")
                    .font(.headline)
                Label(DiscoverPost.eventDate(start), systemImage: "calendar")
                    .font(.subheadline)
                    .foregroundColor(Color.sonexTextSecondary)
                if let end = post.endDate {
                    Label(end > Date() ? "Until \(DiscoverPost.eventDate(end))" : "Ended",
                          systemImage: end > Date() ? "clock" : "calendar.badge.checkmark")
                        .font(.subheadline)
                        .foregroundColor(end > Date() ? Color.sonexTextSecondary : Color.sonexError)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        } else if isAuthor, let end = post.endDate {
            VStack(alignment: .leading, spacing: 8) {
                Text("Expires")
                    .font(.headline)
                Label(end > Date() ? end.formatted(.relative(presentation: .named)) : "Expired",
                      systemImage: end > Date() ? "clock" : "clock.badge.xmark")
                    .font(.subheadline)
                    .foregroundColor(end > Date() ? Color.sonexTextSecondary : Color.sonexError)
                Text("Only you can see this")
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
    
    // MARK: - Helper Methods
    
    private func loadPostDetails() async {
        if post.type.supportsRSVP {
            await loadUserRSVP()
            await loadRSVPCount()
        }
    }
    
    private func loadUserRSVP() async {
        isLoadingRSVP = true
        defer { isLoadingRSVP = false }
        
        do {
            userRSVP = try await dbManager.getCurrentUserRSVP(for: post.id)
        } catch {
            print("Failed to load user RSVP: \(error)")
        }
    }
    
    private var rsvpSummary: String {
        let interested = rsvpCount - goingCount
        switch (goingCount, interested) {
        case (0, _): return "\(interested) interested"
        case (_, 0): return "\(goingCount) going"
        default: return "\(goingCount) going · \(interested) interested"
        }
    }

    private func loadRSVPCount() async {
        do {
            let rsvps = try await dbManager.fetchRSVPs(for: post.id)
            await MainActor.run {
                rsvpCount = rsvps.filter { $0.status != .notGoing }.count
                goingCount = rsvps.filter { $0.status == .going }.count
            }
        } catch {
            print("Failed to load RSVP count: \(error)")
        }
    }
    
    private func loadLinkedRecord(recordId: String) async {
        do {
            // Try to fetch the specific record by ID
            // Since we don't have a direct fetchVinylEntry(by id:) method,
            // we'll need to search through all crates or use a different approach
            
            // First, try to get all crates and search through them
            let crates = try await dbManager.fetchCratesWithCounts()
            var foundRecord: VinylEntry?
            
            for crate in crates {
                let entries = try await dbManager.fetchVinylEntries(inCrate: crate.id)
                if let record = entries.first(where: { $0.id == recordId }) {
                    foundRecord = record
                    break
                }
            }
            
            await MainActor.run {
                if let record = foundRecord {
                    linkedRecord = record
                } else {
                    // Create a fallback record if not found
                    linkedRecord = VinylEntry(
                        id: recordId,
                        ownerId: post.authorId ?? "",
                        musicBrainzReleaseId: nil,
                        nfcTagHash: nil,
                        title: "Unknown Record",
                        artist: "Unknown Artist",
                        label: nil,
                        year: nil,
                        format: nil,
                        mediaGrade: nil,
                        gradeNotes: nil,
                        coverArtUrl: nil,
                        forSale: false,
                        askingPrice: nil,
                        createdAt: post.createdAt ?? ISO8601DateFormatter().string(from: Date()),
                        catalogNumber: nil,
                        matrixCode: nil,
                        barcode: nil,
                        releaseEdition: .standard,
                        editionNotes: nil,
                        sleeveGrade: nil
                    )
                }
            }
        } catch {
            print("Failed to load linked record: \(error)")
            // Create a fallback record if needed
            await MainActor.run {
                linkedRecord = VinylEntry(
                    id: recordId,
                    ownerId: post.authorId ?? "",
                    musicBrainzReleaseId: nil,
                    nfcTagHash: nil,
                    title: "Unknown Record",
                    artist: "Unknown Artist",
                    label: nil,
                    year: nil,
                    format: nil,
                    mediaGrade: nil,
                    gradeNotes: nil,
                    coverArtUrl: nil,
                    forSale: false,
                    askingPrice: nil,
                    createdAt: post.createdAt ?? ISO8601DateFormatter().string(from: Date()),
                    catalogNumber: nil,
                    matrixCode: nil,
                    barcode: nil,
                    releaseEdition: .standard,
                    editionNotes: nil,
                    sleeveGrade: nil
                )
            }
        }
    }
    
    private func loadLinkedCrate(crateId: String) async {
        do {
            // Fetch the actual crate with record count from the database
            let crates = try await dbManager.fetchCratesWithCounts()
            if let crate = crates.first(where: { $0.id == crateId }) {
                await MainActor.run {
                    linkedCrate = crate
                }
            } else {
                // Fallback: try to fetch basic crate info and get record count separately
                let vinylEntries = try await dbManager.fetchVinylEntries(inCrate: crateId)
                let recordCount = vinylEntries.count
                
                await MainActor.run {
                    linkedCrate = CrateWithCount(
                        id: crateId,
                        ownerId: post.authorId ?? "",
                        name: extractCrateName() ?? "Linked Crate",
                        sortOrder: 0,
                        createdAt: post.createdAt,
                        forSale: false,
                        recordCount: recordCount
                    )
                }
            }
        } catch {
            print("Failed to load linked crate: \(error)")
            // Fallback to mock data if database fetch fails
            await MainActor.run {
                linkedCrate = CrateWithCount(
                    id: crateId,
                    ownerId: post.authorId ?? "",
                    name: extractCrateName() ?? "Linked Crate",
                    sortOrder: 0,
                    createdAt: post.createdAt,
                    forSale: false,
                    recordCount: 0
                )
            }
        }
    }
    
    private func makeCrate(from crateWithCount: CrateWithCount) -> Crate {
        var crate = Crate(
            owner_id: crateWithCount.ownerId,
            name: crateWithCount.name,
            sortOrder: crateWithCount.sortOrder,
            createdAt: crateWithCount.createdAt ?? ISO8601DateFormatter().string(from: Date()),
            for_sale: crateWithCount.forSale
        )
        // Assign the real ID so fetchVinylEntries queries the correct crate
        // instead of the fresh UUID() produced by the memberwise initializer.
        crate.id = crateWithCount.id
        return crate
    }
    
    private func getCrateIdFromMetadata() -> String? {
        // Extract crate_id from metadata if it exists
        if let metadata = post.metadata,
           let crateIdValue = metadata["crate_id"] {
            // Use a mirror to access the internal value property safely
            let mirror = Mirror(reflecting: crateIdValue)
            if let value = mirror.children.first(where: { $0.label == "value" })?.value {
                return value as? String
            }
        }
        return nil
    }
    
    private func extractCrateName() -> String? {
        // Try to extract crate name from title or metadata
        return post.title
    }
    
    private func deletePost() async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await dbManager.deactivateDiscoverPost(post.id)
            // The map refreshes from the live broadcast; the profile listens here.
            NotificationCenter.default.post(name: .userStatsDidChange, object: nil)
            dismiss()
        } catch {
            actionError = error.localizedDescription
        }
    }
}

// MARK: - Supporting Views

// MARK: - Record Preview Card
struct RecordPreviewCard: View {
    let record: VinylEntry
    let onTap: () -> Void
    
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                // Album artwork
                CoverImage(url: record.coverArtUrl) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(1, contentMode: .fill)
                    case .failure(_), .empty:
                        Rectangle()
                            .fill(Color.sonexSurfaceElevated)
                            .overlay(
                                Image(systemName: "music.note")
                                    .font(.title2)
                                    .foregroundColor(Color.sonexTextSecondary)
                            )
                    @unknown default:
                        Rectangle()
                            .fill(Color.sonexSurfaceElevated)
                    }
                }
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .shadow(color: .black.opacity(0.1), radius: 2, x: 0, y: 1)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title)
                        .font(.headline)
                        .lineLimit(2)
                    
                    Text(record.artist)
                        .font(.subheadline)
                        .foregroundColor(Color.sonexTextSecondary)
                        .lineLimit(1)
                    
                    if let year = record.year {
                        Text(String(year)) // not "2,021" (BUG-37)
                            .font(.caption)
                            .foregroundColor(Color.sonexTextSecondary)
                    }
                }
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
            }
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Record Detail View
struct RecordDetailView: View {
    let record: VinylEntry
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Album artwork and basic info
                    HStack(alignment: .top, spacing: 20) {
                        CoverImage(url: record.coverArtUrl) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .aspectRatio(1, contentMode: .fill)
                            case .failure(_), .empty:
                                Rectangle()
                                    .fill(Color.sonexSurfaceElevated)
                                    .overlay(
                                        Image(systemName: "music.note")
                                            .font(.largeTitle)
                                            .foregroundColor(Color.sonexTextSecondary)
                                    )
                            @unknown default:
                                Rectangle()
                                    .fill(Color.sonexSurfaceElevated)
                            }
                        }
                        .frame(width: 150, height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(color: .black.opacity(0.2), radius: 8, x: 0, y: 4)
                        
                        VStack(alignment: .leading, spacing: 8) {
                            Text(record.title)
                                .font(.title2)
                                .fontWeight(.bold)
                            
                            Text(record.artist)
                                .font(.title3)
                                .foregroundColor(Color.sonexTextSecondary)
                            
                            if let label = record.label {
                                Text(label)
                                    .font(.subheadline)
                                    .foregroundColor(Color.sonexTextSecondary)
                            }
                            
                            if let year = record.year {
                                Text(String(year)) // not "2,021" (BUG-37)
                                    .font(.subheadline)
                                    .foregroundColor(Color.sonexTextSecondary)
                            }
                        }
                        
                        Spacer()
                    }
                    
                    // Additional details
                    if let format = record.format {
                        detailRow(title: "Format", value: format)
                    }
                    
                    if let catalogNumber = record.catalogNumber {
                        detailRow(title: "Catalog Number", value: catalogNumber)
                    }
                    
                    Spacer()
                }
                .padding()
            }
            .background(Color.sonexBackground)
            .navigationTitle("Record Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
    
    private func detailRow(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(Color.sonexTextSecondary)
                .textCase(.uppercase)
            Text(value)
                .font(.body)
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Crate Preview Card
struct CratePreviewCard: View {
    let crate: CrateWithCount
    let onTap: () -> Void
    
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                // Crate icon (fallback to SF Symbol if crate.png doesn't exist)
                Group {
                    if let image = UIImage(named: "crate.png") {
                        Image(uiImage: image)
                            .resizable()
                    } else {
                        Image(systemName: "archivebox.fill")
                            .font(.system(size: 28))
                            .foregroundColor(Color.sonexWarning)
                    }
                }
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .shadow(color: .black.opacity(0.1), radius: 2, x: 0, y: 1)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(crate.name)
                        .font(.headline)
                    
                    Text("\(crate.recordCount) records")
                        .font(.caption)
                        .foregroundColor(Color.sonexTextSecondary)
                }
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
            }
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - RSVP View
struct RSVPView: View {
    let post: DiscoverPost
    let currentRSVP: EventRSVP?
    let onRSVPUpdate: (EventRSVP?) -> Void
    
    @Environment(\.dismiss) private var dismiss
    @State private var dbManager = SonexDBManager.shared
    @State private var selectedStatus: RSVPStatus = .interested
    @State private var isSubmitting = false
    @State private var showingError = false
    @State private var errorMessage = ""
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 32) {
                    // Header
                    VStack(spacing: 16) {
                        Image(systemName: post.type.icon)
                            .font(.system(size: 48))
                            .foregroundColor(post.type.color)
                        
                        Text("RSVP to \(post.type.displayName)")
                            .font(.title2)
                            .fontWeight(.bold)
                        
                        Text(post.title ?? "Event")
                            .font(.subheadline)
                            .foregroundColor(Color.sonexTextSecondary)
                    }
                    
                    // RSVP Options
                    VStack(spacing: 16) {
                        ForEach([RSVPStatus.going, .interested], id: \.self) { status in
                            RSVPOptionButton(
                                status: status,
                                isSelected: selectedStatus == status,
                                onTap: { selectedStatus = status }
                            )
                        }
                    }
                    
                    Spacer()
                    
                    // Action Buttons
                    VStack(spacing: 16) {
                        if currentRSVP != nil {
                            Button("Remove RSVP") {
                                Task {
                                    await removeRSVP()
                                }
                            }
                            .foregroundColor(Color.sonexError)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .disabled(isSubmitting)
                        }
                        
                        Button {
                            Task {
                                await submitRSVP()
                            }
                        } label: {
                            HStack {
                                if isSubmitting {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexMilk))
                                        .scaleEffect(0.8)
                                }
                                Text(currentRSVP == nil ? "Submit RSVP" : "Update RSVP")
                            }
                            .foregroundColor(isSubmitting ? Color.sonexMilk.opacity(0.6) : Color.sonexTextOnAccent)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(isSubmitting ? Color.sonexSurfaceElevated : Color.sonexAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(isSubmitting)
                    }
                    .padding(.horizontal)
                }
                .padding()
            }
            .background(Color.sonexBackground)
            .navigationTitle("RSVP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            selectedStatus = currentRSVP?.status ?? .interested
        }
        .alert("Error", isPresented: $showingError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage)
        }
    }
    
    private func submitRSVP() async {
        isSubmitting = true
        defer { isSubmitting = false }
        
        do {
            try await dbManager.createRSVP(eventId: post.id, status: selectedStatus)
            
            // Create updated RSVP for callback
            let updatedRSVP = EventRSVP(
                id: UUID().uuidString,
                eventId: post.id,
                userId: "", // Would be filled by the server
                status: selectedStatus,
                createdAt: ISO8601DateFormatter().string(from: Date())
            )
            
            onRSVPUpdate(updatedRSVP)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            showingError = true
        }
    }
    
    private func removeRSVP() async {
        isSubmitting = true
        defer { isSubmitting = false }
        
        do {
            try await dbManager.removeRSVP(for: post.id)
            onRSVPUpdate(nil)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            showingError = true
        }
    }
}

// MARK: - RSVP Option Button
struct RSVPOptionButton: View {
    let status: RSVPStatus
    let isSelected: Bool
    let onTap: () -> Void
    
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                Image(systemName: status.icon)
                    .foregroundColor(isSelected ? Color.sonexMilk : status.color)
                    .font(.system(size: 20, weight: .medium))
                
                Text(status.displayName)
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundColor(isSelected ? Color.sonexMilk : Color.sonexMilk)
                
                Spacer()
                
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(Color.sonexMilk)
                        .font(.system(size: 20, weight: .medium))
                }
            }
            .padding()
            .background(
                isSelected 
                ? AnyView(LinearGradient(
                    colors: [status.color, status.color.opacity(0.8)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                : AnyView(Color.clear.background(.ultraThinMaterial))
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isSelected)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Public Crate View
struct PublicCrateView: View {
    let crate: Crate
    @State private var vinylEntries: [VinylEntry] = []
    @State private var isLoading = true
    @State private var currentUserId: String?
    /// Viewer's wishlist (album match keys), to sticker albums they're looking for.
    @State private var wishlistKeys: Set<String> = []
    @State private var dbManager = SonexDBManager.shared
    @Environment(\.dismiss) private var dismiss

    /// True when the signed-in user owns this crate — used to suppress the offer button.
    private var isOwner: Bool {
        guard let currentUserId else { return false }
        return crate.owner_id == currentUserId
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if isLoading {
                    VStack(spacing: 16) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle())
                            .scaleEffect(1.2)
                        Text("Loading crate...")
                            .font(.subheadline)
                            .foregroundColor(Color.sonexTextSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
                } else if vinylEntries.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "music.note.house")
                            .font(.system(size: 48))
                            .foregroundColor(Color.sonexTextSecondary)
                        Text("This crate is empty")
                            .font(.title2)
                            .fontWeight(.semibold)
                        Text("No records have been added to this crate yet.")
                            .font(.subheadline)
                            .foregroundColor(Color.sonexTextSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
                } else {
                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 16),
                        GridItem(.flexible(), spacing: 16)
                    ], spacing: 16) {
                        ForEach(vinylEntries, id: \.id) { vinyl in
                            PublicVinylCard(
                                vinyl: vinyl,
                                isOwner: isOwner,
                                isOnViewersWishlist: !isOwner && wishlistKeys.contains(vinyl.albumMatchKey)
                            )
                        }
                    }
                    .padding()
                }
            }
            .background(Color.sonexBackground)
            .navigationTitle(crate.name)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .task {
            await loadData()
        }
    }

    private func loadData() async {
        async let entriesTask = dbManager.fetchVinylEntries(inCrate: crate.id)
        async let userIdTask = dbManager.getCurrentSonexUserId()
        async let wishlistTask = dbManager.wishlistAlbumKeys()
        wishlistKeys = await wishlistTask

        do {
            let (entries, userId) = try await (entriesTask, userIdTask)
            self.vinylEntries = entries
            self.currentUserId = userId
        } catch {
            print("Failed to load crate data: \(error)")
        }
        self.isLoading = false
    }
}

// MARK: - Public Vinyl Card
struct PublicVinylCard: View {
    let vinyl: VinylEntry
    /// When true the viewer owns the crate, so the offer/message button is hidden.
    var isOwner: Bool = false
    /// The same album is on the viewer's wishlist (SNX-67).
    var isOnViewersWishlist: Bool = false
    @State private var showingMakeOffer = false

    private var formattedPrice: String? {
        guard vinyl.forSale, let price = vinyl.askingPrice, price > 0 else { return nil }
        return String(format: "$%.0f", price)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Cover Art — tapping navigates to AlbumDetailsView
            NavigationLink(destination: AlbumDetailsView(vinyl: vinyl)) {
                coverArtImage
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .topTrailing) {
                        if let price = formattedPrice {
                            Text(price)
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundColor(Color.sonexMilk)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.sonexSuccess, in: RoundedRectangle(cornerRadius: 4))
                                .padding(6)
                        }
                    }
                    .coverStickers(CoverStickers(vinyl: vinyl, isWishlisted: isOnViewersWishlist, size: 26), inset: 6)
            }
            .buttonStyle(.plain)

            // Title, artist, and optional action button
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(vinyl.title)
                        .font(.caption)
                        .fontWeight(.medium)
                        .lineLimit(2)

                    Text(vinyl.artist)
                        .font(.caption2)
                        .foregroundColor(Color.sonexTextSecondary)
                        .lineLimit(1)
                }

                // "Message Seller" button — only for records listed for sale that the viewer doesn't own
                if vinyl.forSale && !isOwner {
                    Button {
                        showingMakeOffer = true
                    } label: {
                        Label("Message Seller", systemImage: "message")
                            .font(.caption2)
                            .fontWeight(.medium)
                            .foregroundColor(Color.sonexTextOnAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .sheet(isPresented: $showingMakeOffer) {
            MakeOfferView(targetRecord: vinyl)
        }
    }

    @ViewBuilder
    private var coverArtImage: some View {
        CoverImage(url: vinyl.coverArtUrl) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .aspectRatio(1, contentMode: .fill)
            case .failure(_):
                Rectangle()
                    .fill(Color.sonexSurfaceElevated)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.title)
                            .foregroundColor(Color.sonexTextSecondary)
                    )
            case .empty:
                Rectangle()
                    .fill(Color.sonexSurfaceElevated)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle())
                            .scaleEffect(0.8)
                    )
            @unknown default:
                Rectangle()
                    .fill(Color.sonexSurfaceElevated)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.title)
                            .foregroundColor(Color.sonexTextSecondary)
                    )
            }
        }
    }
}
// MARK: - Create Discover Post View
struct CreateDiscoverPostView: View {
    let viewModel: DiscoverViewModel
    @Environment(\.dismiss) private var dismiss
    
    @State private var selectedType: DiscoverPostType = .crateDrop
    @State private var title: String = ""
    @State private var description: String = ""
    @State private var eventStart: Date = Self.defaultStart
    @State private var eventEnd: Date = Self.defaultStart.addingTimeInterval(3 * 3600)
    /// The prefilled copy currently in the fields, so switching type replaces
    /// it but never something the user typed.
    @State private var defaultTitle = ""
    @State private var defaultDescription = ""
    @State private var useCustomLocation = false
    @State private var customLocation: SonexLocation?
    @State private var customAddress: String = ""
    @State private var isSearchingLocation = false
    @State private var locationSearchError: String?
    @State private var showingLocationError = false
    @State private var trackRSVPs = true
    @State private var selectedCrate: CrateWithCount?
    @State private var selectedRecord: VinylEntry?
    @State private var showingCrateSelection = false
    @State private var showingRecordSelection = false
    @State private var selectedExpirationOption: CrateDropExpiration = .oneHour
    @State private var scoutingExpiration: ScoutingExpiration = .threeDays

    /// Tomorrow at the next whole hour.
    private static var defaultStart: Date {
        let tomorrow = Date().addingTimeInterval(24 * 3600)
        let cal = Calendar.current
        return cal.nextDate(after: tomorrow, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? tomorrow
    }

    /// How long a Scouting post stays up (owner, Nov 20: limited time, like a crate drop).
    enum ScoutingExpiration: String, CaseIterable {
        case oneDay = "1 day"
        case threeDays = "3 days"
        case oneWeek = "1 week"

        var timeInterval: TimeInterval {
            switch self {
            case .oneDay: return 86_400
            case .threeDays: return 3 * 86_400
            case .oneWeek: return 7 * 86_400
            }
        }
    }

    /// Events (DJ set, swap meet, collection sale, general event) have a start and end.
    private var isEventType: Bool {
        switch selectedType {
        case .recordSwap, .collectionSale, .djSet, .event: return true
        default: return false
        }
    }
    @State private var isCreating = false
    @State private var showingError = false
    @State private var errorMessage = ""
    @State private var dbManager = SonexDBManager.shared
    @State private var userCrates: [CrateWithCount] = []
    @State private var wishlistRecords: [VinylEntry] = []
    @State private var currentUser: SonexUser?
    
    enum CrateDropExpiration: String, CaseIterable {
        case oneHour = "1 hour"
        case threeHours = "3 hours"
        case fiveHours = "5 hours"
        
        var timeInterval: TimeInterval {
            switch self {
            case .oneHour: return 3600
            case .threeHours: return 10800
            case .fiveHours: return 18000
            }
        }
    }
    
    var body: some View {
        NavigationStack {
            Form {
                typeSection

                // Events: when, then where (owner, Nov 20).
                if isEventType {
                    eventTimingSection
                }

                if selectedType.supportsCustomLocation {
                    locationSection
                }

                // Scouting: what you're looking for comes before the crate you'd trade from.
                if selectedType.supportsRecordLinking {
                    recordSection
                }

                // Crate drops / scouting link the crate before the details;
                // events link it after the description.
                if selectedType.supportsCrateLinking && !isEventType {
                    crateSection
                }

                detailsSection

                if selectedType.supportsCrateLinking && isEventType {
                    crateSection
                }

                if selectedType.supportsRSVP {
                    rsvpSection
                }

                if selectedType == .crateDrop {
                    crateDropSection
                } else if selectedType == .scouting {
                    scoutingExpirationSection
                }
                
                Section {
                    Button(action: {
                        Task {
                            await createPost()
                        }
                    }) {
                        HStack {
                            if isCreating {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexMilk))
                                    .scaleEffect(0.8)
                            }
                            Text(isCreating ? "Creating..." : "Create Post")
                        }
                        .fontWeight(.semibold)
                        .foregroundColor(isCreating || !isFormValid ? Color.sonexMilk.opacity(0.6) : Color.sonexTextOnAccent)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(isCreating || !isFormValid ? Color.sonexSurfaceElevated : Color.sonexAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(isCreating || !isFormValid)
                }
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(Color.sonexBackground)
            .navigationTitle("New Discover Post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
            .alert("Error", isPresented: $showingError) {
                Button("OK") { }
            } message: {
                Text(errorMessage)
            }
            .sheet(isPresented: $showingCrateSelection) {
                CrateSelectionSheet(
                    crates: userCrates,
                    selectedCrate: selectedCrate,
                    onSelection: { crate in
                        selectedCrate = crate
                        showingCrateSelection = false
                    }
                )
            }
            .sheet(isPresented: $showingRecordSelection) {
                RecordSelectionSheet(
                    records: wishlistRecords,
                    selectedRecord: selectedRecord,
                    onSelection: { record in
                        selectedRecord = record
                        showingRecordSelection = false
                        applyDefaultCopy() // "Looking for <title>"
                    }
                )
            }
        }
        .task {
            await loadUserData()
            setupDefaultValues()
        }
        .onChange(of: selectedType) { _, newType in
            setupDefaultValues()
        }
        .onChange(of: customAddress) { oldValue, newValue in
            // Clear the selected location if the user manually edits the address
            if customLocation != nil && newValue != oldValue {
                customLocation = nil
            }
        }
    }
    
    // MARK: - Form Sections
    
    private var availablePostTypes: [DiscoverPostType] {
        if currentUser?.isSignature == true {
            return DiscoverPostType.userCreatableTypes
        } else {
            return DiscoverPostType.freeUserCreatableTypes
        }
    }
    
    private var typeSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                Text("Post Type")
                    .font(.headline)
                
                Picker("Type", selection: $selectedType) {
                    ForEach(availablePostTypes, id: \.self) { type in
                        Label(type.displayName, systemImage: type.icon)
                            .tag(type)
                    }
                }
                .pickerStyle(.menu)
                
                Text(selectedType.description)
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
                
                // Show upgrade prompt for non-signature users
                if currentUser?.isSignature != true && !DiscoverPostType.signatureUserOnlyTypes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Signature Features")
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundColor(Color.sonexWarning)
                        
                        ForEach(DiscoverPostType.signatureUserOnlyTypes, id: \.self) { type in
                            Label(type.displayName, systemImage: type.icon)
                                .font(.caption)
                                .foregroundColor(Color.sonexTextSecondary)
                        }
                        
                        Button("Upgrade to Sonex Signature") {
                            // Handle upgrade
                        }
                        .font(.caption)
                        .foregroundColor(Color.sonexWarning)
                    }
                    .padding()
                    .background(Color.sonexWarning.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .listRowBackground(Color.clear)
    }
    
    @ViewBuilder
    private var locationSection: some View {
        Section("Location") {
            if selectedType == .recordSwap {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(Color.sonexWarning)
                        Text("Use Public Locations")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundColor(Color.sonexWarning)
                    }
                    
                    Text("For safety, we recommend using public locations like record stores, cafes, or community centers for record swaps.")
                        .font(.caption)
                        .foregroundColor(Color.sonexTextSecondary)
                }
                .padding()
                .background(Color.sonexWarning.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            
            Toggle("Use custom location", isOn: $useCustomLocation)
            
            if useCustomLocation {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        TextField("Address or location name", text: $customAddress)
                            .textInputAutocapitalization(.words)
                            .onSubmit {
                                Task {
                                    await searchForLocation()
                                }
                            }
                        
                        Button {
                            Task {
                                await searchForLocation()
                            }
                        } label: {
                            if isSearchingLocation {
                                ProgressView()
                                    .scaleEffect(0.8)
                            } else {
                                Image(systemName: "magnifyingglass")
                            }
                        }
                        .disabled(customAddress.isEmpty || isSearchingLocation)
                    }
                    
                    // Location search results
                    if let location = customLocation {
                        locationPreviewCard(for: location)
                    } else if customAddress.isEmpty {
                        Text("Enter an address to search for a location")
                            .font(.caption)
                            .foregroundColor(Color.sonexTextSecondary)
                    }
                }
            } else {
                Text("Will use your current location")
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
            }
        }
        .alert("Location Search Failed", isPresented: $showingLocationError) {
            Button("OK") { }
        } message: {
            Text(locationSearchError ?? "Unable to find the specified location. Please try a different address.")
        }
    }
    
    @ViewBuilder
    private var recordSection: some View {
        Section("Looking For") {
            if let record = selectedRecord {
                HStack {
                    CoverImage(url: record.coverArtUrl) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .aspectRatio(1, contentMode: .fill)
                        case .failure(_), .empty:
                            Rectangle()
                                .fill(Color.sonexSurfaceElevated)
                                .overlay(
                                    Image(systemName: "music.note")
                                        .foregroundColor(Color.sonexTextSecondary)
                                )
                        @unknown default:
                            Rectangle()
                                .fill(Color.sonexSurfaceElevated)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text(record.artist)
                            .font(.caption)
                            .foregroundColor(Color.sonexTextSecondary)
                            .lineLimit(1)
                    }
                    
                    Spacer()
                    
                    Button("Change") {
                        showingRecordSelection = true
                    }
                    .font(.caption)
                }
            } else {
                Button("Select Record from Wishlist") {
                    showingRecordSelection = true
                }
            }
            
            Text("Select a record from your wishlist that you're looking for")
                .font(.caption)
                .foregroundColor(Color.sonexTextSecondary)
        }
    }
    
    @ViewBuilder
    private var crateSection: some View {
        Section("Linked Crate") {
            if let crate = selectedCrate {
                HStack {
                    VStack(alignment: .leading) {
                        Text(crate.name)
                            .font(.subheadline.weight(.medium))
                        Text("\(crate.recordCount) records")
                            .font(.caption)
                            .foregroundColor(Color.sonexTextSecondary)
                    }
                    
                    Spacer()
                    
                    Button("Change") {
                        showingCrateSelection = true
                    }
                    .font(.caption)
                }
            } else {
                Button("Select Crate") {
                    showingCrateSelection = true
                }
            }
            
            if selectedType == .crateDrop {
                Text("For crate drops, this will be automatically set to your 'For Sale' crate")
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
            } else if selectedType == .recordSwap {
                Text("Link a crate to generate interest in your swap meet")
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
            } else if selectedType == .scouting {
                Text("Link your 'For Sale' crate for potential swap offers")
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
            } else if selectedType == .djSet {
                Text("Link a crate so people can see what you're spinning")
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
            }
        }
    }
    
    private var detailsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                Text("Details")
                    .font(.headline)
                
                TextField("Title", text: $title, prompt: Text("Enter post title"))
                    .textFieldStyle(.roundedBorder)
                
                VStack(alignment: .leading, spacing: 8) {
                    Text("Description")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    
                    TextField("Enter post description", text: $description, axis: .vertical)
                        .lineLimit(3...6)
                        .textInputAutocapitalization(.sentences)
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
        .listRowBackground(Color.clear)
    }
    
    @ViewBuilder
    private var rsvpSection: some View {
        Section("RSVP") {
            Toggle("Allow RSVPs", isOn: $trackRSVPs)
            
            if trackRSVPs {
                Text("Users will be able to RSVP as 'Going' or 'Interested'")
                    .font(.caption)
                    .foregroundColor(Color.sonexTextSecondary)
            }
        }
    }
    
    @ViewBuilder
    private var crateDropSection: some View {
        Section("Expiration") {
            Picker("Expires in", selection: $selectedExpirationOption) {
                ForEach(CrateDropExpiration.allCases, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.menu)
            
            Text("Crate drop will expire after the selected time")
                .font(.caption)
                .foregroundColor(Color.sonexTextSecondary)
        }
    }
    
    @ViewBuilder
    private var scoutingExpirationSection: some View {
        Section("Expiration") {
            Picker("Expires in", selection: $scoutingExpiration) {
                ForEach(ScoutingExpiration.allCases, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.menu)

            Text("Your scouting post comes down after the selected time")
                .font(.caption)
                .foregroundColor(Color.sonexTextSecondary)
        }
    }

    @ViewBuilder
    private var eventTimingSection: some View {
        Section("Event Start") {
            DatePicker("Starts",
                      selection: $eventStart,
                      in: Date()...,
                      displayedComponents: [.date, .hourAndMinute])
            DatePicker("Ends",
                      selection: $eventEnd,
                      in: eventStart.addingTimeInterval(15 * 60)...,
                      displayedComponents: [.date, .hourAndMinute])
        }
        .onChange(of: eventStart) { oldStart, newStart in
            // Keep the same length when the start moves.
            let length = max(eventEnd.timeIntervalSince(oldStart), 15 * 60)
            eventEnd = newStart.addingTimeInterval(length)
        }
    }
    
    // MARK: - Computed Properties
    
    private var isFormValid: Bool {
        switch selectedType {
        case .crateDrop:
            return selectedCrate != nil
        case .scouting:
            return selectedRecord != nil
        case .recordSwap, .collectionSale, .djSet, .event:
            return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && eventEnd > eventStart
        case .recordStore, .dancingBar, .listeningSpace:
            return false // These types cannot be created by users
        }
    }
    
    // MARK: - Helper Methods
    
    private func loadUserData() async {
        do {
            let crates = try await dbManager.fetchCratesWithCounts()
            let user = try await dbManager.fetchCurrentUser()
            
            // Load wishlist records for scouting posts
            var wishlistEntries: [VinylEntry] = []
            if let wishlistCrate = crates.first(where: { $0.name.lowercased() == "wishlist" }) {
                wishlistEntries = try await dbManager.fetchVinylEntries(inCrate: wishlistCrate.id)
            }
            
            await MainActor.run {
                self.userCrates = crates
                self.currentUser = user
                self.wishlistRecords = wishlistEntries
            }
        } catch {
            print("Failed to load user data: \(error)")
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
        if selectedType == .scouting { selectedRecord = nil }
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
            copy = ("\(possessive) Crate Drop",
                    "Fresh crate of records up for grabs nearby. Come dig through what I'm selling!")
        case .scouting:
            copy = (selectedRecord.map { "Looking for \($0.title)" } ?? "On the hunt",
                    "Got a copy? Send me an offer. I can trade from my For Sale crate.")
        case .recordSwap:
            copy = ("\(possessive) Record Swap", "Bring some, swap some. All genres welcome.")
        case .collectionSale:
            copy = ("\(possessive) Collection Sale", "Downsizing my collection. Everything's tagged and priced.")
        case .djSet:
            copy = ("\(name) Live", "Spinning vinyl all night. Come through!")
        case .event, .recordStore, .listeningSpace, .dancingBar:
            copy = ("", "")
        }
        if title.isEmpty || title == defaultTitle { title = copy.title }
        if description.isEmpty || description == defaultDescription { description = copy.description }
        defaultTitle = copy.title
        defaultDescription = copy.description
    }
    
    private func searchForLocation() async {
        guard !customAddress.isEmpty else { return }
        
        isSearchingLocation = true
        locationSearchError = nil
        
        defer {
            isSearchingLocation = false
        }
        
        do {
            let geocoder = CLGeocoder()
            let placemarks = try await geocoder.geocodeAddressString(customAddress)
            
            guard let placemark = placemarks.first,
                  let coordinate = placemark.location?.coordinate else {
                await MainActor.run {
                    locationSearchError = "No results found for '\(customAddress)'. Please try a more specific address."
                    showingLocationError = true
                    customLocation = nil
                }
                return
            }
            
            await MainActor.run {
                customLocation = SonexLocation(
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude
                )
                
                // Update the address field with the formatted result if available
                if let formattedAddress = formatPlacemark(placemark) {
                    customAddress = formattedAddress
                }
                
                print("📍 [CreateDiscoverPostView] Found location: \(coordinate.latitude), \(coordinate.longitude)")
            }
        } catch {
            await MainActor.run {
                locationSearchError = "Failed to search for location: \(error.localizedDescription)"
                showingLocationError = true
                customLocation = nil
                print("❌ [CreateDiscoverPostView] Geocoding failed: \(error)")
            }
        }
    }
    
    private func formatPlacemark(_ placemark: CLPlacemark) -> String? {
        var components: [String] = []
        
        if let name = placemark.name {
            components.append(name)
        }
        if let locality = placemark.locality {
            components.append(locality)
        }
        if let administrativeArea = placemark.administrativeArea {
            components.append(administrativeArea)
        }
        if let country = placemark.country {
            components.append(country)
        }
        
        return components.isEmpty ? nil : components.joined(separator: ", ")
    }
    
    @ViewBuilder
    private func locationPreviewCard(for location: SonexLocation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Selected Location", systemImage: "location.fill")
                    .font(.caption.weight(.medium))
                    .foregroundColor(Color.sonexSuccess)
                
                Spacer()
                
                Button("Clear") {
                    customLocation = nil
                    customAddress = ""
                }
                .font(.caption)
                .foregroundColor(Color.sonexError)
            }
            
            // Map Preview
            Map(bounds: MapCameraBounds(
                minimumDistance: 1000,
                maximumDistance: 10000
            )) {
                Marker("Selected Location", 
                       coordinate: CLLocationCoordinate2D(
                        latitude: location.latitude,
                        longitude: location.longitude
                       ))
                .tint(Color.sonexError)
            }
            .frame(height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .allowsHitTesting(false)
            
            // Coordinates
            Text("Coordinates: \(location.latitude, specifier: "%.4f"), \(location.longitude, specifier: "%.4f")")
                .font(.caption2)
                .foregroundColor(Color.sonexTextSecondary)
                .monospaced()
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
    
    private func createPost() async {
        isCreating = true
        defer { isCreating = false }
        
        do {
            let location: SonexLocation
            let address: String?
            
            if useCustomLocation, let customLoc = customLocation {
                location = customLoc
                address = customAddress.isEmpty ? nil : customAddress
            } else {
                guard let userLocation = viewModel.userLocation else {
                    throw DiscoverError.locationRequired
                }
                location = userLocation
                address = nil
            }
            
            // Events: shown from now until they end, with their start time.
            // Crate drops / scouting: a limited lifetime from now.
            let expiresAt: Date?
            let startsAt: Date?
            switch selectedType {
            case .crateDrop:
                expiresAt = Date().addingTimeInterval(selectedExpirationOption.timeInterval)
                startsAt = nil
            case .scouting:
                expiresAt = Date().addingTimeInterval(scoutingExpiration.timeInterval)
                startsAt = nil
            default:
                expiresAt = eventEnd
                startsAt = eventStart
            }
            
            // Prepare metadata with crate ID and/or record ID if selected
            var metadata: [String: SonexShared.AnyCodable]?
            if let crate = selectedCrate {
                metadata = ["crate_id": SonexShared.AnyCodable(crate.id)]
            }
            
            let recordId: String?
            if selectedType.supportsRecordLinking, let record = selectedRecord {
                recordId = record.id
            } else {
                recordId = nil
            }
            
            // Use the enhanced createDiscoverPost method that automatically refreshes
            try await viewModel.createDiscoverPost(
                type: selectedType,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : title.trimmingCharacters(in: .whitespacesAndNewlines),
                description: description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : description.trimmingCharacters(in: .whitespacesAndNewlines),
                expiresAt: expiresAt,
                startsAt: startsAt,
                location: location,
                address: address,
                metadata: metadata,
                recordId: recordId
            )
            
            // Create RSVP for the creator if RSVP tracking is enabled
            if selectedType.supportsRSVP && trackRSVPs {
                // This is now handled automatically in the viewModel's createDiscoverPost method
            }
            
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            showingError = true
            print("Failed to create post: \(error)")
        }
    }
}

// MARK: - Crate Selection Sheet
struct CrateSelectionSheet: View {
    let crates: [CrateWithCount]
    let selectedCrate: CrateWithCount?
    let onSelection: (CrateWithCount) -> Void
    
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationStack {
            List {
                ForEach(crates, id: \.id) { crate in
                    Button {
                        onSelection(crate)
                    } label: {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(crate.name)
                                    .font(.body)
                                    .fontWeight(.medium)
                                
                                Text("\(crate.recordCount) records")
                                    .font(.caption)
                                    .foregroundColor(Color.sonexTextSecondary)
                            }
                            
                            Spacer()
                            
                            if selectedCrate?.id == crate.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(Color.sonexAccent)
                                    .font(.title3)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.sonexBackground)
            .navigationTitle("Select Crate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Discover View
struct DiscoverTabView: View {
    @State private var viewModel = DiscoverViewModel()
    @State private var showingNewPost = false
    @State private var showingPostList = false
    @State private var mapCameraPosition = MapCameraPosition.automatic
    /// True while the map is moving because we re-centred it on the user.
    @State private var isRecenteringOnUser = false

    /// Default Discover zoom (~2 km across): used on first load and whenever
    /// the user taps the recenter button.
    private static let defaultZoom = MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
    
    var body: some View {
        NavigationStack {
            ZStack {
                // Map View
                mapView
                
                // Search radius indicator for free users
                if viewModel.currentUser?.isSignature == false {
                    VStack {
                        HStack {
                            Spacer()
                            SearchRadiusIndicator(
                                radiusInMeters: viewModel.maxSearchRadius,
                                isSignatureUser: viewModel.currentUser?.isSignature ?? false
                            )
                            .padding(.trailing, 16)
                            .padding(.top, 16)
                        }
                        Spacer()
                    }
                }
                
                // Signature: reload posts for the area now on screen
                VStack {
                    if viewModel.canReloadAtMapCenter {
                        reloadAtMapCenterButton
                            .padding(.top, 12)
                    }
                    Spacer()
                }
                .animation(.easeInOut(duration: 0.2), value: viewModel.canReloadAtMapCenter)

                // Floating Add Button
                floatingAddButton
            }
            .onAppear {
                print("🚀 [DiscoverTabView] View appeared - requesting location permission")
                Task {
                    await viewModel.loadCurrentUser()
                    viewModel.requestLocationPermission()
                    print("🔄 [DiscoverTabView] Loading initial discover posts...")
                    await viewModel.loadDiscoverPosts()
                }
            }
            .onChange(of: viewModel.userLocation) { _, newLocation in
                guard let location = newLocation else { return }
                // Follow the user until they move the map themselves; after that,
                // location updates don't re-centre it or reload posts — they can
                // use "Reload posts here" (Signature) or the location button.
                if !viewModel.userHasMovedMap {
                    recenterOnUser()
                } else if viewModel.loadedCenter == nil {
                    // First fix: always load something.
                    Task { await viewModel.loadDiscoverPosts(near: location) }
                }
            }
            .task { await viewModel.listenForPostChanges() }
            .onReceive(NotificationCenter.default.publisher(for: .discoverPostRemoved)) { note in
                guard let id = note.object as? String else { return }
                viewModel.discoverPosts.removeAll { $0.id == id }
            }
            // Re-evaluate expired pins every 60 seconds while the view is on screen.
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
                // Triggering a server refresh also prunes server-side expired posts.
                Task { await viewModel.refreshDiscoverPosts() }
            }
            .sheet(isPresented: $showingNewPost) {
                CreateDiscoverPostView(viewModel: viewModel)
            }
            .sheet(isPresented: $showingPostList) {
                DiscoverPostListView(viewModel: viewModel)
            }
            .sheet(isPresented: $viewModel.showingTypeFilter) {
                PostTypeFilterSheet(
                    selectedTypes: $viewModel.selectedPostTypes,
                    isSignatureUser: viewModel.currentUser?.isSignature ?? false,
                    onApply: viewModel.updateTypeFilter
                )
            }
            .alert("Location Permission Required", isPresented: $viewModel.showingLocationAlert) {
                Button("Settings") {
                    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(settingsURL)
                    }
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Please allow location access to discover vinyl events and posts near you.")
            }
            .alert("Upgrade to Signature", isPresented: $viewModel.showingUpgradePrompt) {
                Button("Learn More") {
                    // Handle upgrade flow
                }
                Button("Not Now", role: .cancel) { }
            } message: {
                Text("Get unlimited discover radius and advanced filtering with Sonex Signature.")
            }
        }
        .navigationTitle("Discover")
        .navigationBarTitleDisplayMode(.large)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if viewModel.currentUser?.isSignature == true {
                    Button {
                        viewModel.showingTypeFilter = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                            if viewModel.selectedPostTypes.count < DiscoverPostType.allCases.count {
                                Text("\(viewModel.selectedPostTypes.count)")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.sonexAccent, in: Capsule())
                                    .foregroundColor(Color.sonexTextOnAccent)
                            }
                        }
                    }
                } else {
                    Button {
                        viewModel.showingUpgradePrompt = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "crown.fill")
                                .foregroundColor(.sonexAccent)
                            Text("Upgrade")
                                .font(.caption)
                                .fontWeight(.semibold)
                        }
                    }
                }
            }
            
            ToolbarItem(placement: .topBarTrailing) {
                Button("Refresh") {
                    Task {
                        print("🔄 [DiscoverTabView] Manual refresh triggered")
                        await viewModel.refreshDiscoverPosts()
                    }
                }
                .disabled(viewModel.isLoadingPosts)
            }
        }
    }
    
    // MARK: - View Components
    
    private var mapView: some View {
        Map(position: $mapCameraPosition) {
            // User location marker
            if let userLocation = viewModel.userLocation {
                Marker("You", 
                       coordinate: CLLocationCoordinate2D(
                        latitude: userLocation.latitude,
                        longitude: userLocation.longitude
                       ))
                .tint(.sonexAccent)
                
                // Search radius circle for free users
                if viewModel.currentUser?.isSignature == false {
                    MapCircle(
                        center: CLLocationCoordinate2D(
                            latitude: userLocation.latitude,
                            longitude: userLocation.longitude
                        ),
                        radius: viewModel.maxSearchRadius
                    )
                    .foregroundStyle(Color.sonexAccent.opacity(0.1))
                    .stroke(Color.sonexAccent, lineWidth: 2)
                }
            }
            
            // Discover posts markers — already filtered for type and expiration
            ForEach(viewModel.filteredDiscoverPosts) { post in
                if let latitude = post.visibleLatitude, let longitude = post.visibleLongitude {
                    Annotation(
                        post.title ?? post.type.displayName,
                        coordinate: CLLocationCoordinate2D(
                            latitude: latitude,
                            longitude: longitude
                        )
                    ) {
                        DiscoverPostMarker(post: post)
                            .onAppear {
                                print("📍 [Map] Displaying annotation for post: \(post.title ?? "No title") at \(latitude), \(longitude)")
                            }
                    }
                } else {
                    let _ = print("⚠️ [Map] Skipping post with no coordinates: \(post.title ?? "No title")")
                }
            }
        }
        // Retro theme: muted map so the warm pins and Neon "You" stand out,
        // with a warm Espresso wash over Apple's cool dark style.
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .overlay {
            Color.sonexEspresso.opacity(0.28)
                .blendMode(.multiply)
                .allowsHitTesting(false)
                .ignoresSafeArea()
        }
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        // Track where the map is once the user stops moving it (SNX-66).
        .onMapCameraChange(frequency: .onEnd) { context in
            viewModel.mapCenter = context.region.center
            if isRecenteringOnUser {
                isRecenteringOnUser = false   // our own move, not the user's
            } else if viewModel.loadedCenter != nil {
                // Ignore the map's initial settle before anything has loaded.
                viewModel.userHasMovedMap = true
            }
        }
    }

    /// Signature: shown once the map has moved away from the loaded area.
    private var reloadAtMapCenterButton: some View {
        Button {
            Task { await viewModel.reloadAtMapCenter() }
        } label: {
            Label("Reload posts here", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityHint("Loads the posts nearest the area shown on the map")
    }
    
    /// Moves the map back to the user at the default zoom, resumes following
    /// their location, and loads the posts around them.
    private func recenterOnUser() {
        guard let location = viewModel.userLocation else {
            viewModel.requestLocationPermission()
            return
        }
        isRecenteringOnUser = true
        viewModel.userHasMovedMap = false
        withAnimation(.easeInOut(duration: 0.35)) {
            mapCameraPosition = .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude),
                span: Self.defaultZoom
            ))
        }
        Task { await viewModel.loadDiscoverPosts(near: location) }
    }

    /// Opens the Nearby Posts list (owner, Nov 20).
    private var postListButton: some View {
        Button { showingPostList = true } label: {
            Image(systemName: "list.bullet")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.sonexAccent)
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
                .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 3)
        }
        .accessibilityLabel("Show nearby posts as a list")
    }

    /// Replaces MapUserLocationButton, which keeps the current zoom.
    private var recenterButton: some View {
        Button(action: recenterOnUser) {
            Image(systemName: "location.fill")
                .font(.title3)
                .foregroundStyle(Color.sonexAccent)
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
                .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 3)
        }
        .accessibilityLabel("Recenter on my location")
    }

    private var floatingAddButton: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(spacing: 12) {
                    postListButton
                    recenterButton
                    Button(action: {
                        showingNewPost = true
                    }) {
                        Image(systemName: "plus")
                            .font(.title2)
                            .fontWeight(.semibold)
                            .foregroundColor(Color.sonexMilk)
                            .frame(width: 56, height: 56)
                            .background(LinearGradient.sonexSecondaryGradient, in: Circle())
                            .shadow(color: .black.opacity(0.3), radius: 8, x: 0, y: 4)
                    }
                }
                .padding(.trailing, 20)
                .padding(.bottom, 100) // Account for tab bar
            }
        }
    }
}

// MARK: - Post Type Filter Sheet
struct PostTypeFilterSheet: View {
    @Binding var selectedTypes: Set<DiscoverPostType>
    let isSignatureUser: Bool
    let onApply: (Set<DiscoverPostType>) -> Void
    @Environment(\.dismiss) private var dismiss
    
    @State private var workingSelection: Set<DiscoverPostType>
    
    init(selectedTypes: Binding<Set<DiscoverPostType>>, isSignatureUser: Bool, onApply: @escaping (Set<DiscoverPostType>) -> Void) {
        self._selectedTypes = selectedTypes
        self.isSignatureUser = isSignatureUser
        self.onApply = onApply
        self._workingSelection = State(initialValue: selectedTypes.wrappedValue)
    }
    
    var body: some View {
        NavigationStack {
            Group {
                if !isSignatureUser {
                    // Upgrade prompt for free users
                    VStack(spacing: 24) {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 48))
                            .foregroundColor(.sonexAccent)
                        
                        Text("Premium Feature")
                            .font(.title2)
                            .fontWeight(.bold)
                        
                        Text("Post type filtering is available for Sonex Signature members. Upgrade to filter discover posts by event type and see more posts in your area.")
                            .font(.subheadline)
                            .foregroundColor(Color.sonexTextSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        
                        Button("Upgrade to Signature") {
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.sonexAccent)
                        
                        Spacer()
                    }
                    .padding()
                } else {
                    // Filter interface for signature users
                    Form {
                        Section {
                            ForEach(DiscoverPostType.allCases, id: \.self) { postType in
                                Button {
                                    if workingSelection.contains(postType) {
                                        workingSelection.remove(postType)
                                    } else {
                                        workingSelection.insert(postType)
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: postType.icon)
                                            .font(.title3)
                                            .foregroundColor(postType.color)
                                            .frame(width: 24)
                                        
                                        Text(postType.displayName)
                                            .foregroundColor(Color.sonexMilk)
                                        
                                        Spacer()
                                        
                                        Image(systemName: workingSelection.contains(postType) ? "checkmark.circle.fill" : "circle")
                                            .foregroundColor(workingSelection.contains(postType) ? Color.sonexAccent : Color.sonexSurfaceElevated)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            Text("Post Types")
                        } footer: {
                            Text("Select the types of discover posts you want to see on the map.")
                        }
                        
                        Section {
                            Button("Select All") {
                                workingSelection = Set(DiscoverPostType.allCases)
                            }
                            
                            Button("Deselect All") {
                                workingSelection.removeAll()
                            }
                            .foregroundColor(Color.sonexError)
                        }
                    }
                }
            }
            .navigationTitle("Filter Posts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                
                if isSignatureUser {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply") {
                            selectedTypes = workingSelection
                            onApply(workingSelection)
                            dismiss()
                        }
                        .disabled(workingSelection.isEmpty)
                    }
                }
            }
        }
    }
}

// MARK: - Search Radius Indicator
struct SearchRadiusIndicator: View {
    let radiusInMeters: Double
    let isSignatureUser: Bool
    
    private var radiusText: String {
        if radiusInMeters >= 1000 {
            let km = radiusInMeters / 1000
            return String(format: "%.0fkm radius", km)
        } else {
            return String(format: "%.0fm radius", radiusInMeters)
        }
    }
    
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "location.circle")
                .foregroundColor(isSignatureUser ? .sonexAccent : Color.sonexAccent)
            
            Text(radiusText)
                .font(.caption)
                .fontWeight(.medium)
            
            if !isSignatureUser {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundColor(Color.sonexWarning)
                    .font(.caption)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

// MARK: - Record Selection Sheet
struct RecordSelectionSheet: View {
    let records: [VinylEntry]
    let selectedRecord: VinylEntry?
    let onSelection: (VinylEntry) -> Void
    
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationStack {
            List {
                if records.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "music.note.house")
                            .font(.system(size: 48))
                            .foregroundColor(Color.sonexTextSecondary)
                        
                        Text("No Wishlist Records")
                            .font(.title2)
                            .fontWeight(.semibold)
                        
                        Text("Add records to your wishlist to use them in scouting posts")
                            .font(.subheadline)
                            .foregroundColor(Color.sonexTextSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(records, id: \.id) { record in
                        Button {
                            onSelection(record)
                        } label: {
                            HStack(spacing: 16) {
                                CoverImage(url: record.coverArtUrl) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image
                                            .resizable()
                                            .aspectRatio(1, contentMode: .fill)
                                    case .failure(_), .empty:
                                        Rectangle()
                                            .fill(Color.sonexSurfaceElevated)
                                            .overlay(
                                                Image(systemName: "music.note")
                                                    .foregroundColor(Color.sonexTextSecondary)
                                            )
                                    @unknown default:
                                        Rectangle()
                                            .fill(Color.sonexSurfaceElevated)
                                    }
                                }
                                .frame(width: 50, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(record.title)
                                        .font(.body)
                                        .fontWeight(.medium)
                                        .lineLimit(2)
                                    
                                    Text(record.artist)
                                        .font(.subheadline)
                                        .foregroundColor(Color.sonexTextSecondary)
                                        .lineLimit(1)
                                    
                                    if let year = record.year {
                                        Text(String(year)) // not "2,021" (BUG-37)
                                            .font(.caption)
                                            .foregroundColor(Color.sonexTextSecondary)
                                    }
                                }
                                
                                Spacer()
                                
                                if selectedRecord?.id == record.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(Color.sonexAccent)
                                        .font(.title3)
                                }
                            }
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.sonexBackground)
            .navigationTitle("Select Record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Error Types
enum DiscoverError: LocalizedError {
    case locationRequired
    case networkError
    case unauthorized
    
    var errorDescription: String? {
        switch self {
        case .locationRequired:
            return "Location access is required to create discover posts"
        case .networkError:
            return "Network error occurred"
        case .unauthorized:
            return "You must be signed in to create posts"
        }
    }
}
