import Foundation
import UserNotifications

enum RefreshNotifications {
    private static let identifierPrefix = "blackbundle.refresh."

    static func identifier(for appID: UUID) -> String {
        identifierPrefix + appID.uuidString
    }

    static func isAuthorized() async -> Bool {
        let settings = await withCheckedContinuation { (continuation: CheckedContinuation<UNNotificationSettings, Never>) in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings)
            }
        }

        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied, .notDetermined:
            return false
        @unknown default:
            return false
        }
    }

    static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .sound, .badge]
            ) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    static func schedule(app: LibraryApp, leadDays: Int) async {
        let center = UNUserNotificationCenter.current()
        let identifier = identifier(for: app.id)
        center.removePendingNotificationRequests(withIdentifiers: [identifier])

        guard app.signedFileName != nil,
              let expiration = app.signedProfileExpiration else {
            return
        }

        let days = max(1, leadDays)
        let now = Date()
        guard expiration > now else { return }

        let reminderDay = Calendar.current.date(byAdding: .day, value: -days, to: expiration) ?? now

        var components = Calendar.current.dateComponents([.year, .month, .day], from: reminderDay)
        components.hour = 10
        components.minute = 0

        let trigger: UNNotificationTrigger
        if let fireDate = Calendar.current.date(from: components), fireDate > now {
            trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        } else {
            // Already inside the reminder window (or enabling reminders late):
            // deliver a reminder shortly instead of silently dropping it.
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false)
        }

        let content = UNMutableNotificationContent()
        content.title = "Refresh \(app.displayName)"
        content.body = "The signing profile expires \(Formatters.day(expiration)). Open Black Bundle to refresh automatically, or import a fresh profile if auto-refresh is off."
        content.sound = .default
        content.userInfo = ["appID": app.id.uuidString]

        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            center.add(request) { _ in
                continuation.resume(returning: ())
            }
        }
    }

    static func cancel(appID: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [identifier(for: appID)]
        )
    }

    static func cancelAll() async {
        let center = UNUserNotificationCenter.current()
        let requests = await withCheckedContinuation { (continuation: CheckedContinuation<[UNNotificationRequest], Never>) in
            center.getPendingNotificationRequests { requests in
                continuation.resume(returning: requests)
            }
        }
        let identifiers = requests
            .map(\.identifier)
            .filter { $0.hasPrefix(identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }
}
