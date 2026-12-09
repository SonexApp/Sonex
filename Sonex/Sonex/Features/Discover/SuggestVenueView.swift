//
//  SuggestVenueView.swift
//  Sonex
//
//  SNX-80: suggest a missing record store, listening space or dancing bar.
//  The Sonex team reviews each one and publishes accepted places as venues.
//  The location is the pin the user places on the map (rounded to ~110 m on
//  the server); it is never taken from the phone without them seeing it.
//

import SwiftUI
import MapKit
import Supabase
import SonexShared

struct SuggestVenueView: View {
    /// Where the map starts (the Discover map's center); the user moves it.
    let startCenter: CLLocationCoordinate2D?

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var type: DiscoverPostType = .recordStore
    @State private var address = ""
    @State private var website = ""
    @State private var note = ""
    @State private var camera: MapCameraPosition
    @State private var center: CLLocationCoordinate2D?
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var sent = false

    private static let types: [DiscoverPostType] = [.recordStore, .listeningSpace, .dancingBar]

    init(startCenter: CLLocationCoordinate2D?) {
        self.startCenter = startCenter
        let fallback = CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060)
        _camera = State(initialValue: .region(MKCoordinateRegion(
            center: startCenter ?? fallback,
            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))))
        _center = State(initialValue: startCenter)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var websiteIsValid: Bool {
        let w = website.trimmingCharacters(in: .whitespaces)
        return w.isEmpty || ((w.hasPrefix("https://") || w.hasPrefix("http://")) && URL(string: w) != nil)
    }
    private var canSend: Bool {
        trimmedName.count >= 2 && center != nil && websiteIsValid && note.count <= 1000 && !isSending
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    Picker("Type", selection: $type) {
                        ForEach(Self.types, id: \.self) { Text($0.displayName).tag($0) }
                    }
                }
                Section {
                    ZStack {
                        Map(position: $camera)
                            .onMapCameraChange(frequency: .onEnd) { context in center = context.region.center }
                        Image(systemName: "mappin")
                            .font(.title)
                            .foregroundStyle(Color.sonexSpicy)
                            .offset(y: -14)
                            .allowsHitTesting(false)
                    }
                    .frame(height: 220)
                    .listRowInsets(EdgeInsets())
                    TextField("Address (optional)", text: $address)
                } header: {
                    Text("Where is it?")
                } footer: {
                    Text("Move the map so the pin is on the place. Only this pin is sent.")
                }
                Section {
                    TextField("Website (optional)", text: $website)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !websiteIsValid {
                        Text("Start the website with https://").font(.caption).foregroundStyle(Color.sonexError)
                    }
                    TextField("Anything we should know? (optional)", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section {
                    Button {
                        Task { await send() }
                    } label: {
                        Text(isSending ? "Sending…" : "Send Suggestion")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!canSend)
                } footer: {
                    Text("The Sonex team reviews every suggestion before it appears on the map.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.sonexBackground)
            .navigationTitle("Suggest a Place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .errorAlert($errorMessage)
            .alert("Thanks!", isPresented: $sent) {
                Button("OK") { dismiss() }
            } message: {
                Text("We'll take a look at \(trimmedName).")
            }
        }
    }

    private func send() async {
        guard let center else { return }
        isSending = true
        defer { isSending = false }
        do {
            try await SonexDBManager.shared.suggestVenue(
                name: trimmedName, type: type, coordinate: center,
                address: address, website: website, note: note)
            sent = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

extension SonexDBManager {
    /// SNX-80: `suggest_venue` (5 a day per user; location rounded server-side).
    func suggestVenue(name: String, type: DiscoverPostType, coordinate: CLLocationCoordinate2D,
                      address: String, website: String, note: String) async throws {
        guard userID != nil else { throw SonexDBError.notAuthenticated }
        guard isOnline else { throw SonexDBError.noNetworkConnection }
        nonisolated struct Params: Encodable, Sendable {
            let p_name: String
            let p_venue_type: String
            let p_latitude: Double
            let p_longitude: Double
            let p_address: String?
            let p_website: String?
            let p_note: String?
        }
        func clean(_ s: String) -> String? {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        let venueType: String
        switch type {
        case .listeningSpace: venueType = "listening_space"
        case .dancingBar: venueType = "dancing_bar"
        default: venueType = "record_store"
        }
        try await supabase.rpc("suggest_venue", params: Params(
            p_name: name, p_venue_type: venueType,
            p_latitude: coordinate.latitude, p_longitude: coordinate.longitude,
            p_address: clean(address), p_website: clean(website), p_note: clean(note))).execute()
    }
}
