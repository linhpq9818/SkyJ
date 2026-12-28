import UIKit
import UserNotifications

extension Notification.Name {
    static let skyReminderOpened = Notification.Name("skyexplorer.reminderOpened")
}

@MainActor
final class ReminderDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let timestamp = info["time"] as? Double else { return }
        let identifier = response.notification.request.identifier
        let target = info["target"] as? Data
        await MainActor.run {
            let payload: [String: Any] = ["time": timestamp, "id": identifier, "target": target ?? Data()]
            UserDefaults.standard.set(payload, forKey: "skyexplorer.pendingReminder")
            NotificationCenter.default.post(name: .skyReminderOpened, object: nil, userInfo: payload)
        }
    }
}
