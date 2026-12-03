import Foundation
@preconcurrency import UserNotifications

/// Posts the user-visible notification for events the user did not trigger
/// directly (a sensitive clip auto-cleared). Never includes clip content.
enum CaptureNotifier {
    /// Requests authorization on first use, then delivers. Silently does nothing
    /// outside an app bundle (unit tests, `swift run`), where UserNotifications
    /// has no identity to notify as.
    static func post(title: String, body: String) {
        let delivery = self.delivery
        guard delivery.isAppBundle() else { return }
        delivery.requestAuthorization { granted in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            delivery.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// The system calls behind `post`; tests replace `delivery` with a recorder.
    struct Delivery: @unchecked Sendable {
        var isAppBundle: () -> Bool
        var requestAuthorization: (@escaping @Sendable (Bool) -> Void) -> Void
        var add: (UNNotificationRequest) -> Void

        static let live = Delivery(
            isAppBundle: { Bundle.main.bundleURL.pathExtension == "app" },
            requestAuthorization: { completion in
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in completion(granted) }
            },
            add: { UNUserNotificationCenter.current().add($0) })
    }

    nonisolated(unsafe) static var delivery = Delivery.live
}
