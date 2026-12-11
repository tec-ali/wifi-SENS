import Foundation
import UserNotifications

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    private var lastSent: [String: Date] = [:]

    func setup() {
        UNUserNotificationCenter.current().delegate = self
    }

    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func notifyMotion(level: Double, deviceName: String) {
        let d = UserDefaults.standard
        guard d.object(forKey: "notifyEnabled") == nil || d.bool(forKey: "notifyEnabled") else { return }
        let cooldown = d.object(forKey: "notifyCooldown") as? Double ?? 30
        guard Date().timeIntervalSince(lastSent[deviceName] ?? .distantPast) >= cooldown else { return }
        lastSent[deviceName] = Date()

        let content = UNMutableNotificationContent()
        content.title = L("Motion detected – %@", deviceName)
        content.body = L("Someone is moving (level %@ %%).", "\(Int(level))")
        content.sound = (d.object(forKey: "notifySound") == nil || d.bool(forKey: "notifySound")) ? .default : nil
        content.interruptionLevel = .timeSensitive
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func sendTest() {
        let content = UNMutableNotificationContent()
        content.title = L("Motion detected")
        content.body = L("Test: this is what a RuView notification looks like.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // show as a banner in the foreground too
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}
