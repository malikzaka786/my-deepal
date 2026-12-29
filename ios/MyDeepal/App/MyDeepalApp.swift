import BackgroundTasks
import DeepalKit
import SwiftUI
import UserNotifications

@main
struct MyDeepalApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(model: AppServices.shared.model)
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { BackgroundRefresh.schedule() } }
    }
}

/// Now and then reads the service's copy while the app is closed, which never wakes the car. Registered here because
/// SwiftUI's `backgroundTask` makes the app lose its accent colour on iOS 26.
@MainActor private enum BackgroundRefresh {
    private static let id = (Bundle.main.bundleIdentifier ?? "") + ".refresh"

    /// Must run before the app finishes launching.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                schedule()
                let work = Task {
                    await AppServices.shared.model.backgroundRefresh()
                    task.setTaskCompleted(success: !Task.isCancelled)
                }
                task.expirationHandler = { work.cancel() }
            }
        }
    }

    /// Asks iOS for a moment in the background: when the seat timer ends, or in an hour. iOS picks the time and may skip it.
    static func schedule() {
        guard !AppEnvironment.isFixtureMode else { return }
        let request = BGAppRefreshTaskRequest(identifier: id)
        let hour = Date(timeIntervalSinceNow: 60 * 60)
        request.earliestBeginDate = min(AppServices.shared.model.seats.timerEnd ?? hour, hour)
        try? BGTaskScheduler.shared.submit(request)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        AppServices.shared.start()
        BackgroundRefresh.register()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.hexString
        Task { await AppServices.shared.registrar.setDeviceToken(hex) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        // Normal on the simulator and on builds without the push entitlement; the app works without pushes.
    }

    /// A silent push (content-available): re-read the car so the widget and the next launch are current.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await AppServices.shared.model.backgroundRefresh()
        return .newData
    }

    // Alerts arriving while the app is open still show.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    // Tapping an alert opens the app on the alerts list. The seat timer has nothing to show there.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if response.notification.request.identifier != "seat_timer" { AppServices.shared.model.focusAlerts = true }
    }
}
