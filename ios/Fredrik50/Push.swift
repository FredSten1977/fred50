import SwiftUI
import UserNotifications

/// Pushvarsler: iPhonens token sendes til serveren, som sender varsler via Apple (APNs).
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var store: Store?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in await store?.registerDevice(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("Push ikke tilgjengelig: \(error.localizedDescription)")
    }

    /// Trykk på et varsel: åpne riktig sted i appen.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let tab = response.notification.request.content.userInfo["tab"] as? String
        await MainActor.run {
            guard let store else { return }
            switch tab {
            case "messages":
                store.selectedTab = .home
                store.openMessages = true
            case "inbox", "approve":
                if store.isHost { store.selectedTab = .last }
            case "speeches":
                // Verten finner talene under Vert.
                if store.isHost { store.selectedTab = .last }
            default: break
            }
        }
    }

    /// Vis varselet også når appen er åpen.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if notification.request.content.userInfo["tab"] as? String == "messages" {
            await store?.loadMessages()
        }
        if notification.request.content.userInfo["tab"] as? String == "speeches" {
            await store?.loadSpeeches()
        }
        return [.banner, .sound, .list]
    }
}
