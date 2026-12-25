import UserNotifications

/* macOS delivers scheduled alerts even when GitGate is closed. */
final class ExpiryAlerts: NSObject, UNUserNotificationCenterDelegate {
    @MainActor static let shared = ExpiryAlerts()

    // SwiftPM also runs the executable outside an app bundle, without notifications.
    static var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return nil }
        return .current()
    }

    static func interval(until expiry: Date, now: Date = .now) -> TimeInterval? {
        let remaining = expiry.timeIntervalSince(now)
        guard remaining > 60 else { return nil }
        return max(5, remaining - 7 * 86400)
    }

    static func schedule(_ item: Credential) async {
        guard !UserDefaults.standard.bool(forKey: "disableExpiryAlerts"), let expiry = item.expiry, let delay = interval(until: expiry), let center else { return }
        guard (try? await center.requestAuthorization(options: .alert)) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = "GitGate · Expiration du jeton"
        content.body = "Le jeton \(item.displayName) expire le \(expiry.formatted()). Ouvrez GitGate pour le remplacer."
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: item.id.uuidString, content: content, trigger: trigger))
    }

    static func cancel(_ item: Credential) {
        guard let center else { return }
        center.removePendingNotificationRequests(withIdentifiers: [item.id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [item.id.uuidString])
    }

    @MainActor weak var store: Store?

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completion: @escaping @Sendable () -> Void) {
        let id = response.notification.request.identifier
        Task { @MainActor in
            defer { completion() }
            guard let store = ExpiryAlerts.shared.store, store.editor == nil else { return }
            store.refresh()
            if let item = store.config.credentials.first(where: { $0.id.uuidString == id }) {
                store.tab = .tokens
                store.editor = .token(item)
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        completion(.banner)
    }
}
