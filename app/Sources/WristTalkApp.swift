import SwiftUI
import UserNotifications
import WatchKit

@main
struct WristTalkApp: App {
    @WKApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = Model.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if model.token.isEmpty { SignUpView() } else { FriendsView() }
            }
            .environmentObject(model)
            .task(id: phase) {
                // Checks for messages every 3 seconds, only while the app is on screen.
                while phase == .active && !Task.isCancelled {
                    await model.refresh()
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
    }
}

final class AppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        if !Model.shared.token.isEmpty { Self.askForNotifications() }
    }

    static func askForNotifications() {
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            WKApplication.shared().registerForRemoteNotifications()
        }
    }

    func didRegisterForRemoteNotifications(withDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { await Model.shared.sendPushToken(hex) }
    }

    func didFailToRegisterForRemoteNotificationsWithError(_ error: Error) {
        print("Push registration failed: \(error)")
    }
}
