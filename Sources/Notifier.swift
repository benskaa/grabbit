import AppKit
import UserNotifications

/// macOS notifications. Clicking a "saved" notification shows the file in Finder.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    func setup() {
        center.delegate = self
        let show = UNNotificationAction(identifier: "show", title: "Show in Finder", options: [.foreground])
        let open = UNNotificationAction(identifier: "open", title: "Open post", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "saved", actions: [show], intentIdentifiers: []),
            UNNotificationCategory(identifier: "failed", actions: [open], intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func saved(_ message: String, files: [String]) {
        post(title: "Saved", body: message, category: "saved", info: ["files": files])
    }

    func failed(_ message: String, link: String?) {
        var info: [String: Any] = [:]
        if let link { info["link"] = link }
        post(title: "Couldn't save", body: message, category: "failed", info: info)
    }

    private func post(title: String, body: String, category: String, info: [String: Any]) {
        guard Config.shared.notifications else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        content.userInfo = info
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let files = info["files"] as? [String], !files.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(files.map { URL(fileURLWithPath: $0) })
        } else if let link = info["link"] as? String, let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
        done()
    }
}
