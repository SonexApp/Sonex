//
//  PushNotifications.swift
//  Sonex
//
//  SNX-25 (REQ-16): APNs registration and notification handling.
//
//  • After sign-in, RootView calls `PushNotifications.shared.enable()`: asks for
//    permission once, then registers with APNs.
//  • The device token is sent to `register_device_token` (and removed on
//    sign-out), so pushes reach whoever is signed in on this phone.
//  • The server (send-push Edge Function) sends: new messages, offer changes
//    (offer / counter / accept / decline / complete) and RSVPs on your posts.
//  • Foreground: shown as a banner, except for the exchange already on screen.
//  • Tap: opens the Exchange tab (exchange pushes) or Discover (RSVPs).
//

import SwiftUI
import UIKit
import UserNotifications
import SonexShared

final class SonexAppDelegate: NSObject, UIApplicationDelegate {
    /// Retained here: UNUserNotificationCenter holds its delegate weakly.
    private let notificationDelegate = NotificationDelegate()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = notificationDelegate
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { await PushNotifications.shared.didReceive(token: token) }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Simulators and builds without the Push capability land here; the app
        // works without push, so this isn't shown to the user.
        print("⚠️ [Push] APNs registration failed: \(error.localizedDescription)")
    }
}

@MainActor
final class PushNotifications: NSObject {
    static let shared = PushNotifications()

    /// The exchange currently open on screen; its pushes aren't bannered.
    var visibleExchangeId: String?
    /// Where a tapped notification wants to go; RootView observes it.
    var pendingDestination: SonexTab? {
        didSet { if pendingDestination != nil { NotificationCenter.default.post(name: .pushNavigation, object: nil) } }
    }

    private static let tokenKey = "sonex.apnsToken"
    private var token: String? {
        get { UserDefaults.standard.string(forKey: Self.tokenKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.tokenKey) }
    }

    /// APNs environment of this build: debug builds talk to the sandbox,
    /// TestFlight / App Store builds to production.
    private var environment: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    /// Ask once for permission, then register (and refresh the token each launch).
    func enable() async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        let status = await center.notificationSettings().authorizationStatus
        guard granted || status == .authorized || status == .provisional else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func didReceive(token newToken: String) async {
        token = newToken
        do {
            try await SonexDBManager.shared.registerDeviceToken(newToken, environment: environment)
        } catch {
            print("⚠️ [Push] Couldn't register device token: \(error.localizedDescription)")
        }
    }

    /// Call before signing out so the next account on this phone doesn't get
    /// this account's notifications.
    func signOutCleanup() async {
        guard let token else { return }
        await SonexDBManager.shared.unregisterDeviceToken(token)
    }
}

/// Receives notification callbacks. Deliberately *not* main-actor isolated:
/// iOS calls these on a background queue, and with the module's default
/// MainActor isolation a main-actor conformance trapped on the isolation check
/// when a notification was tapped (device test, Nov 19). It reads only the
/// payload here and hops to the main thread for anything app-side.
nonisolated final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let exchangeId = notification.request.content.userInfo["exchange_id"] as? String
        DispatchQueue.main.async {
            let onScreen = MainActor.assumeIsolated {
                exchangeId != nil && exchangeId == PushNotifications.shared.visibleExchangeId
            }
            completionHandler(onScreen ? [] : [.banner, .list, .sound])
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let type = response.notification.request.content.userInfo["type"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                PushNotifications.shared.pendingDestination = (type == "post") ? .discover : .exchange
            }
            completionHandler()
        }
    }
}

extension Notification.Name {
    /// A tapped notification asked to open a tab (`PushNotifications.pendingDestination`).
    static let pushNavigation = Notification.Name("SonexPushNavigation")
}
