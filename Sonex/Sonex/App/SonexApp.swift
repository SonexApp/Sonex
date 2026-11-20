//
//  SonexAPp.swift
//  Sonex
//
//  Created by Ricardo Payares on 3/31/26.
//

import SwiftUI
import SonexShared

@main
struct SonexApp: App {
    @UIApplicationDelegateAdaptor(SonexAppDelegate.self) private var appDelegate

    @State private var router = TabRouter()
    @State private var dbManager = SonexDBManager.shared
    @State private var nfcManager = NFCManager()
    @State private var backgroundNFCManager = BackgroundNFCManager.shared

    init() {
        SonexTheme.applyUIKitAppearance() // dark modern-retro palette for UIKit chrome
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if dbManager.isAuthenticated {
                    RootView()
                } else {
                    AuthView()
                }
            }
            .floatingKeyboardDismiss()
            .environment(router)
            .environment(nfcManager)
            .preferredColorScheme(.dark)
            .tint(Color.sonexAccent)
            // Text with no explicit color is Milk, not system white.
            .foregroundStyle(Color.sonexMilk)
            .onOpenURL { url in
                print("🚀 App-level URL handler called with: \(url)")
                // Handle background NFC launches at the app level
                backgroundNFCManager.handleBackgroundNFCLaunch(with: url)
            }
        }
    }
}
