import Foundation
import Observation
import RunCore
import UserNotifications

/// Local notifications are the only channel to the band: iOS forwards them (ANCS) and the band vibrates
/// and shows the text. They carry no sound, so the phone stays silent and Spotify is never interrupted or ducked.
@Observable
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var authorized = false
    var denied = false
    @ObservationIgnored private let center = UNUserNotificationCenter.current()

    /// Call at launch: the delegate must be set before any notification arrives.
    func activate() {
        center.delegate = self
        refresh()
    }

    func refresh() {
        center.getNotificationSettings { s in
            DispatchQueue.main.async {
                self.authorized = s.authorizationStatus == .authorized
                self.denied = s.authorizationStatus == .denied
            }
        }
    }

    func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in self.refresh() }
    }

    /// Bundled 0.5 s of silence: a notification "with sound" that makes no sound (some bands skip silent ones).
    static let silentSound = UNNotificationSound(named: UNNotificationSoundName("silence.wav"))

    private func content(_ m: BandMessage, sound: UNNotificationSound? = nil) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = m.title
        c.body = m.body
        c.sound = sound
        c.threadIdentifier = "run"
        return c
    }

    func send(_ m: BandMessage, after delay: TimeInterval = 0, sound: UNNotificationSound? = nil) {
        let id = "rw-\(UUID().uuidString)"
        let trigger = delay > 0 ? UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false) : nil
        center.add(UNNotificationRequest(identifier: id, content: content(m, sound: sound), trigger: trigger))
        // Keep Notification Center tidy; the band has already buzzed by then.
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 120) { [center] in
            center.removeDeliveredNotifications(withIdentifiers: [id])
        }
    }

    /// Replaces all pending (pre-scheduled) notifications. iOS delivers these even if RunWatch is suspended or killed.
    func replaceSchedule(_ items: [ScheduledMessage], now: Date = Date()) {
        center.removeAllPendingNotificationRequests()
        for (n, item) in items.enumerated() {
            let dt = item.date.timeIntervalSince(now)
            guard dt >= 1 else { continue }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: dt, repeats: false)
            center.add(UNNotificationRequest(identifier: "rw-s\(n)", content: content(item.message), trigger: trigger))
        }
    }

    func cancelSchedule() { center.removeAllPendingNotificationRequests() }

    func clearDelivered() { center.removeAllDeliveredNotifications() }

    // Without this, notifications that arrive while RunWatch is open never reach Notification Center,
    // and so never reach the band.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
