//
//  VinylRegistrationData.swift
//  Sonex
//
//  Created by Assistant on 4/8/26.
//

import Foundation
import SonexShared

@Observable
class VinylRegistrationData {
    // NFC Data
    var nfcTagHash: String?
    /// The tag already holds the https link for `nfcTagHash` (pre-encoded,
    /// SNX-85), so the confirmation step links it without writing.
    var tagAlreadyEncoded = false
    
    // Owned vs Wishlist
    var isWishlist: Bool = false
    /// Set by Album Details when a Wishlist album is being added to the
    /// collection (SNX-64): the confirmation then can't restart the flow,
    /// because Album Details needs `registeredVinyl` to finish the move.
    var isWishlistMove = false
    
    // Album Info
    var title: String = ""
    var artist: String = ""
    var label: String = ""
    var year: Int?
    var pressing: String = ""
    var format: String = ""
    var coverArtUrl: String?
    
    // Additional fields for enhanced entry
    var catalogNumber: String = ""
    var matrixCode: String = ""   // Runout A (side A matrix)
    var runoutB: String = ""      // Runout B (side B matrix)
    var barcode: String = ""
    var releaseEdition: ReleaseEdition = .standard
    var editionNotes: String = ""
    var mediaType: MediaType = .vinyl
    
    // Physical description
    var discCount: Int = 1
    var isGatefold: Bool = false
    var vinylColor: String = ""
    var vinylPattern: String = ""
    
    // MusicBrainz data
    var musicBrainzId: String?
    var isLimitedEdition: Bool = false
    
    // Grading
    var mediaGrade: VinylGrade?
    var sleeveGrade: VinylGrade?
    var gradeNotes: String = ""
    
    // Pricing
    var forSale: Bool = false
    var askingPrice: Double?
    var vinylSize: String?
    
    // Current step in registration flow
    var currentStep: RegistrationStep = .recordSearch
    
    // Store the registered vinyl entry
    var registeredVinyl: VinylEntry?
    
    init() {
        // Explicit initializer to resolve ambiguity
    }
    
    enum RegistrationStep: CaseIterable {
        case nfcScan
        case recordSearch      // Step 1: Search by title / artist
        case coverSelect       // Step 2: Pick cover art + choose Owned vs Wishlist
        case albumCodes        // Step 3a: Catalog #, runout A/B, barcode (owned only)
        case albumDescription  // Step 3b: Format, discs, gatefold, pressing (owned only)
        case grading           // Step 4: Media & sleeve grade (owned only)
        case pricing           // Step 5: Listing price
        case confirmation      // Step 6: Summary
        
        // Legacy alias kept so nothing else breaks
        static var albumInfo: RegistrationStep { .recordSearch }
    }
    
    enum MediaType: String, CaseIterable {
        case vinyl = "Vinyl"
        case cd = "CD"
        
        var displayName: String { rawValue }
    }
    
    enum ReleaseEdition: String, CaseIterable {
        case standard = "standard"
        case limitedEdition = "limited"
        case reissue = "reissue"
        
        var displayName: String { rawValue }
    }
    
    enum VinylSize : String, CaseIterable {
        case sevenInch = "7\" Single"
        case tenInch = "10\" EP"
        case twelveInch = "12\" Album"
        
        var displayName: String { rawValue }
    }
    func reset() {
        nfcTagHash = nil
        tagAlreadyEncoded = false
        isWishlist = false
        isWishlistMove = false
        title = ""
        artist = ""
        label = ""
        year = nil
        pressing = ""
        format = ""
        coverArtUrl = nil
        catalogNumber = ""
        matrixCode = ""
        runoutB = ""
        barcode = ""
        releaseEdition = .standard
        editionNotes = ""
        mediaType = .vinyl
        discCount = 1
        isGatefold = false
        vinylColor = ""
        vinylPattern = ""
        musicBrainzId = nil
        isLimitedEdition = false
        mediaGrade = nil
        sleeveGrade = nil
        gradeNotes = ""
        forSale = false
        askingPrice = nil
        currentStep = .recordSearch
        registeredVinyl = nil
    }
    
    var isValid: Bool {
        return !title.isEmpty && !artist.isEmpty && nfcTagHash != nil
    }
    
    /// Steps that should be skipped for wishlist items (codes, description, grading are owned-only).
    private static let wishlistSkippedSteps: Set<RegistrationStep> = [
        .albumCodes, .albumDescription, .grading
    ]

    func nextStep() {
        print("📄 nextStep() called - current step: \(currentStep)")
        guard let currentIndex = RegistrationStep.allCases.firstIndex(of: currentStep),
              currentIndex < RegistrationStep.allCases.count - 1 else {
            print("📄 nextStep() - at last step or invalid index")
            return
        }

        var nextStepIndex = currentIndex + 1

        // Skip owned-only steps when this is a wishlist item
        while nextStepIndex < RegistrationStep.allCases.count &&
              isWishlist &&
              Self.wishlistSkippedSteps.contains(RegistrationStep.allCases[nextStepIndex]) {
            print("📄 nextStep() - skipping step \(RegistrationStep.allCases[nextStepIndex]) for wishlist item")
            nextStepIndex += 1
        }

        // Clear grading data when skipping those steps
        if isWishlist {
            mediaGrade = nil
            sleeveGrade = nil
            gradeNotes = ""
        }

        let finalNextStep = RegistrationStep.allCases[min(nextStepIndex, RegistrationStep.allCases.count - 1)]
        print("📄 nextStep() - moving from \(currentStep) to \(finalNextStep)")
        currentStep = finalNextStep
        print("📄 nextStep() - current step is now: \(currentStep)")
    }

    func previousStep() {
        print("📄 previousStep() called - current step: \(currentStep)")
        guard let currentIndex = RegistrationStep.allCases.firstIndex(of: currentStep),
              currentIndex > 0 else {
            print("📄 previousStep() - at first step or invalid index")
            return
        }

        var previousStepIndex = currentIndex - 1

        // Skip owned-only steps in reverse when this is a wishlist item
        while previousStepIndex > 0 &&
              isWishlist &&
              Self.wishlistSkippedSteps.contains(RegistrationStep.allCases[previousStepIndex]) {
            print("📄 previousStep() - skipping step \(RegistrationStep.allCases[previousStepIndex]) for wishlist item")
            previousStepIndex -= 1
        }

        let finalPreviousStep = RegistrationStep.allCases[max(previousStepIndex, 0)]
        print("📄 previousStep() - moving from \(currentStep) to \(finalPreviousStep)")
        currentStep = finalPreviousStep
        print("📄 previousStep() - current step is now: \(currentStep)")
    }
}
