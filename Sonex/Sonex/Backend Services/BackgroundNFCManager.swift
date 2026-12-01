//
//  BackgroundNFCManager.swift
//  Sonex
//
//  Created by Assistant on 4/14/26.
//

import Foundation
import CoreNFC
import UIKit
import Combine

/// Manages background NFC reading for registered tags
class BackgroundNFCManager: NSObject, ObservableObject {
    static let shared = BackgroundNFCManager()
    
    @Published var isBackgroundReadingEnabled = false
    @Published var lastBackgroundTagHash: String?
    
    private var dbManager = SonexDBManager.shared
    
    private override init() {
        super.init()
        setupBackgroundNFCReading()
    }
    
    private func setupBackgroundNFCReading() {
        // Background NFC reading is automatically enabled on devices that support it
        // when the app has the proper entitlements and Info.plist configuration
        isBackgroundReadingEnabled = NFCNDEFReaderSession.readingAvailable
        
        print("📱 Background NFC reading available: \(isBackgroundReadingEnabled)")
    }
    
    /// The single entry point for `sonex://album/...` links (BUG-24). Tapping
    /// a Spin Tag opens the app with that URL; the tag is held here until
    /// RootView shows the album, so a tap that cold-launches the app (before
    /// sign-in has restored and RootView exists) isn't lost, and it's shown once.
    ///
    /// SNX-85: tags now hold `https://sonex-app.com/tag/<id>`, which arrives
    /// here as a universal link; old `sonex://` tags still work.
    func handleBackgroundNFCLaunch(with url: URL) {
        guard let tagHash = SpinTag.tagId(from: url) else { return }
        print("🏷️ Opened from Spin Tag: \(url)")
        lastBackgroundTagHash = tagHash
    }

    /// Returns the pending tag (once) and clears it.
    func consumePendingTag() -> String? {
        defer { lastBackgroundTagHash = nil }
        return lastBackgroundTagHash
    }
}

// MARK: - Notification Names
extension Notification.Name {
    static let backgroundNFCDetected = Notification.Name("backgroundNFCDetected")
}
