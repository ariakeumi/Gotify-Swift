import Foundation
import UserNotifications

@MainActor
final class NotificationService {
    static let shared = NotificationService()
    private static let localNotificationPrefix = "gotify-"
    static let unreadCountDidChangeNotification = Notification.Name("gotify.unreadCountDidChange")

    private let center = UNUserNotificationCenter.current()
    private var inAppUnreadCount = 0
    private var unreadCountRevision = 0

    private init() {}

    func requestAuthorizationIfNeeded() {
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            DispatchQueue.main.async {
                self.center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
            }
        }
    }

    func postNotification(for message: GotifyMessage) {
        // 系统通知未获授权或未展示时，菜单栏仍会计数。
        publishUnreadCount(inAppUnreadCount + 1)

        let content = UNMutableNotificationContent()
        content.title = message.title.isEmpty ? "Gotify" : message.title
        content.body = message.message
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "\(Self.localNotificationPrefix)\(message.id)-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )

        center.add(request) { _ in }
    }

    func clearDeliveredGotifyNotifications() {
        publishUnreadCount(0)
        let prefix = Self.localNotificationPrefix
        center.getDeliveredNotifications { notifications in
            let identifiers = notifications
                .map(\.request.identifier)
                .filter { $0.hasPrefix(prefix) }

            guard !identifiers.isEmpty else { return }
            DispatchQueue.main.async {
                self.center.removeDeliveredNotifications(withIdentifiers: identifiers)
            }
        }
    }

    func refreshUnreadCount() {
        let revision = unreadCountRevision
        let prefix = Self.localNotificationPrefix
        center.getDeliveredNotifications { notifications in
            let unreadCount = notifications.reduce(into: 0) { partialResult, notification in
                if notification.request.identifier.hasPrefix(prefix) {
                    partialResult += 1
                }
            }
            DispatchQueue.main.async {
                guard self.unreadCountRevision == revision else { return }
                self.publishUnreadCount(unreadCount)
            }
        }
    }

    private func publishUnreadCount(_ count: Int) {
        unreadCountRevision += 1
        inAppUnreadCount = count
        NotificationCenter.default.post(
            name: Self.unreadCountDidChangeNotification,
            object: count
        )
    }
}
