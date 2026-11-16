//
//  SonexAPp.swift
//  Sonex
//
//  Created by Ricardo Payares on 3/31/26.
//

import SwiftUI
import SonexShared
import UserNotifications

@main
struct SonexApp: App {

    @State private var router = TabRouter()
    @State private var dbManager = SonexDBManager.shared
    @State private var nfcManager = NFCManager()
    @State private var backgroundNFCManager = BackgroundNFCManager.shared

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
            .tint(Color.sonexAmber)
            .onOpenURL { url in
                print("🚀 App-level URL handler called with: \(url)")
                // Handle background NFC launches at the app level
                backgroundNFCManager.handleBackgroundNFCLaunch(with: url)
            }
            .task {
                // Request local-notification permission once at launch.
                // The system only shows the prompt the very first time;
                // subsequent calls are silent no-ops.
                let center = UNUserNotificationCenter.current()
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            }
        }
    }
}
