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
//  - Location-based posts: 10 km around free members, 5 km around any area for Signature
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
        return [.crateDrop, .recordSwap, .collectionSale, .scouting, .djSet, .event]
    }
    
    /// Returns the types available for free users
    static var freeUserCreatableTypes: [DiscoverPostType] {
        return [.crateDrop, .djSet] // DJ Sets are free (owner, Nov 20, BUG-36)
    }
    
    /// Returns the types available for signature users only
    static var signatureUserOnlyTypes: [DiscoverPostType] {
        return [.recordSwap, .collectionSale, .scouting, .event]  // Special Events: Signature (Nov 21)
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
        case .recordSwap, .collectionSale, .djSet, .event:
            return true
        case .crateDrop, .scouting, .recordStore, .listeningSpace, .dancingBar:
            return false
        }
    }
    
    /// Returns whether this type supports crate linking
    var supportsCrateLinking: Bool {
        switch self {
        case .crateDrop, .recordSwap, .scouting, .djSet, .event:
            return true
        case .collectionSale, .recordStore, .listeningSpace, .dancingBar:
            return false
        }
    }
    
    /// Returns whether this type supports record linking
    var supportsRecordLinking: Bool {
        switch self {
        case .scouting, .event:   // Special Events can feature one record (optional)
            return true
        case .crateDrop, .recordSwap, .collectionSale, .djSet, .recordStore, .listeningSpace, .dancingBar:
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
    
    /// Returns whether this post type should show author information.
    /// Venues are curated by the Sonex team, so they never do.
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

    /// SNX-103: only posts by people the user follows (map and list share it).
    var followingOnly = false {
        didSet { if followingOnly != oldValue { Task { await refreshDiscoverPosts() } } }
    }

    // MARK: Radius (SNX-93, SNX-104)
    /// Hyper-local radius choices, shown in miles (owner, Dec 9 follow-up).
    /// Kept in metres for the server; every option stays under the tier caps
    /// (3 mi ≈ 4.8 km < 5 km Signature, 6 mi ≈ 9.7 km < 10 km free).
    static let metersPerMile = 1609.344
    static let radiusOptionsMiles: [Double] = [0.25, 0.5, 1, 3, 6]
    static let radiusOptions: [Double] = radiusOptionsMiles.map { $0 * metersPerMile }
    static let defaultRadius: Double = 1 * metersPerMile

    /// The tier cap. The server enforces the same limits
    /// (`nearby_discover_posts`): free members see up to 10 km around them;
    /// Signature members up to 5 km around wherever they take the map, so each
    /// neighborhood is its own discovery (SNX-93, owner Dec 2).
    var maxSearchRadius: Double {
        currentUser?.isSignature == true ? 5000 : 10000
    }

    /// Chips the user's tier allows.
    var availableRadiusOptions: [Double] {
        Self.radiusOptions.filter { $0 <= maxSearchRadius }
    }

    /// The radius the user picked (remembered per user), within the tier cap.
    private var chosenRadius = DiscoverViewModel.defaultRadius
    var searchRadius: Double { min(chosenRadius, maxSearchRadius) }

    func setSearchRadius(_ meters: Double) {
        guard meters != chosenRadius else { return }
        chosenRadius = meters
        if let key = radiusDefaultsKey { UserDefaults.standard.set(meters, forKey: key) }
        Task { await refreshDiscoverPosts() }
    }

    /// Per user, so a shared phone keeps each member's choice. Not sensitive.
    private var radiusDefaultsKey: String? {
        currentUser.map { "discoverRadiusMeters.\($0.id)" }
    }

    // MARK: Map area (SNX-66)
    /// Where the current posts were loaded around.
    private(set) var loadedCenter: SonexLocation?
    /// Center of the visible map, updated when the user stops moving it.
    var mapCenter: CLLocationCoordinate2D?
    /// Once the user pans or zooms, location updates stop re-centering the map.
    var userHasMovedMap = false

    /// Signature users can reload posts for wherever the map now is, once it's
    /// moved meaningfully (≥ 1.5 km ≈ 1 mi, or half a smaller radius, SNX-104) from
    /// the area already loaded.
    var canReloadAtMapCenter: Bool {
        guard currentUser?.isSignature == true, !isLoadingPosts,
              let mapCenter, let loadedCenter else { return false }
        let moved = CLLocation(latitude: mapCenter.latitude, longitude: mapCenter.longitude)
            .distance(from: CLLocation(latitude: loadedCenter.latitude, longitude: loadedCenter.longitude))
        return moved >= min(1500, searchRadius / 2)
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
            if let key = radiusDefaultsKey,
               let saved = UserDefaults.standard.object(forKey: key) as? Double,
               Self.radiusOptions.contains(saved) {
                chosenRadius = saved
            }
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
            discoverPosts = try await dbManager.fetchNearbyDiscoverPosts(
                near: center,
                types: narrowed ? Array(selectedPostTypes) : nil,
                radiusMeters: searchRadius,
                followingOnly: followingOnly)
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
    
    /// Removes expired posts locally (BUG-40). Only touches the array when
    /// something actually expired, so the map doesn't redraw for nothing.
    func pruneExpiredPosts() {
        if discoverPosts.contains(where: isExpired) {
            discoverPosts.removeAll(where: isExpired)
        }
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
                VStack(spacing: 20) {
                    // Header
                    VStack(spacing: 8) {
                        Image(systemName: post.type.icon)
                            .font(.system(size: 30))
                            .foregroundColor(post.type.color)

                        Text("RSVP to \(post.type.displayName)")
                            .font(.title3)
                            .fontWeight(.bold)

                        Text(post.title ?? "Event")
                            .font(.subheadline)
                            .foregroundColor(Color.sonexTextSecondary)
                    }

                    // RSVP Options
                    VStack(spacing: 12) {
                        ForEach([RSVPStatus.going, .interested], id: \.self) { status in
                            RSVPOptionButton(
                                status: status,
                                isSelected: selectedStatus == status,
                                onTap: { selectedStatus = status }
                            )
                        }
                    }
                }
                .padding()
            }
            // BUG-52: the buttons stay pinned at the bottom of the sheet, so
            // Submit / Update / Remove are visible at the half-height detent.
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    if currentRSVP != nil {
                        Button {
                            Task { await removeRSVP() }
                        } label: {
                            Text("Remove")
                                .foregroundColor(Color.sonexError)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(isSubmitting)
                    }

                    Button {
                        Task { await submitRSVP() }
                    } label: {
                        HStack {
                            if isSubmitting {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: Color.sonexMilk))
                                    .scaleEffect(0.8)
                            }
                            Text(currentRSVP == nil ? "Submit RSVP" : "Update RSVP")
                                .fontWeight(.semibold)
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
                .padding(.vertical, 10)
                .background(Color.sonexBackground)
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
        .presentationDetents([.medium, .large])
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
    /// True while the map is moving because we moved it (recenter, radius fit).
    @State private var isRecenteringOnUser = false
    @Environment(TabRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// VIS-35: pins move only while Discover is on screen (like the backdrop).
    private var animatesMarkers: Bool {
        router.selectedTab == .discover && !reduceMotion && scenePhase == .active
    }

    var body: some View {
        NavigationStack {
            ZStack {
                // Map View
                mapView
                
                // SNX-104 radius chips; Signature can reload the area on screen.
                VStack(spacing: 4) {
                    if viewModel.currentUser != nil {
                        DiscoverRadiusChips(viewModel: viewModel)
                    }
                    if viewModel.canReloadAtMapCenter {
                        reloadAtMapCenterButton
                            .padding(.top, 4)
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
                // use "Discover this area" (Signature) or the location button.
                if !viewModel.userHasMovedMap {
                    recenterOnUser()
                } else if viewModel.loadedCenter == nil {
                    // First fix: always load something.
                    Task { await viewModel.loadDiscoverPosts(near: location) }
                }
            }
            // SNX-104: zoom to fit the circle when the radius (or tier cap) changes.
            .onChange(of: viewModel.searchRadius) { fitMapToRadius() }
            .task { await viewModel.listenForPostChanges() }
            .onReceive(NotificationCenter.default.publisher(for: .discoverPostRemoved)) { note in
                guard let id = note.object as? String else { return }
                viewModel.discoverPosts.removeAll { $0.id == id }
            }
            // BUG-40: drop expired pins on the phone every 60 s instead of
            // re-fetching from the server; new and deleted posts still arrive
            // through the live broadcast (listenForPostChanges).
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
                viewModel.pruneExpiredPosts()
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
                Text("Take the map to any neighborhood and discover what's there, plus advanced filtering, with Sonex Signature.")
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
                
            }

            // The area being shown: around the user (free), or around the
            // neighborhood last loaded (Signature, SNX-93).
            if let user = viewModel.currentUser,
               let center = user.isSignature ? viewModel.loadedCenter : viewModel.userLocation {
                MapCircle(
                    center: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
                    radius: viewModel.searchRadius
                )
                .foregroundStyle(Color.sonexAccent.opacity(user.isSignature ? 0.05 : 0.1))
                .stroke(Color.sonexAccent, lineWidth: 2)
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
                        DiscoverPostMarker(post: post, animated: animatesMarkers)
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
            Label("Discover this area", systemImage: "sparkle.magnifyingglass")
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
    
    /// Moves the map back to the user, fitted to the radius, resumes following
    /// their location, and loads the posts around them.
    private func recenterOnUser() {
        guard let location = viewModel.userLocation else {
            viewModel.requestLocationPermission()
            return
        }
        viewModel.userHasMovedMap = false
        moveCamera(to: location)
        Task { await viewModel.loadDiscoverPosts(near: location) }
    }

    /// SNX-104: frames the loaded area's circle (Signature: the neighborhood
    /// loaded; free: around the user).
    private func fitMapToRadius() {
        let isSignature = viewModel.currentUser?.isSignature == true
        guard let center = isSignature ? viewModel.loadedCenter ?? viewModel.userLocation
                                       : viewModel.userLocation else { return }
        moveCamera(to: center)
    }

    /// Centres the map on `center` with the whole search circle in view.
    private func moveCamera(to center: SonexLocation) {
        isRecenteringOnUser = true   // our move, not the user's
        let span = viewModel.searchRadius * 2.3
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
            latitudinalMeters: span, longitudinalMeters: span)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            mapCameraPosition = .region(region)
        }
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
                        
                        Text("Post type filtering is available for Sonex Signature members. Upgrade to filter discover posts by event type and discover other neighborhoods.")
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

// MARK: - Record Selection Sheet
struct RecordSelectionSheet: View {
    let records: [VinylEntry]
    var emptyTitle = "No Wishlist Records"
    var emptyMessage = "Add records to your wishlist to use them in scouting posts"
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
                        
                        Text(emptyTitle)
                            .font(.title2)
                            .fontWeight(.semibold)
                        
                        Text(emptyMessage)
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
                                .clipShape(RoundedRectangle(cornerRadius: CoverStyle.cornerRadius))
                                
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
