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

    func saved(_ message: String, files: [String], title: String? = nil) {
        post(title: title ?? "Grabbed", body: message, category: "saved", info: ["files": files])
    }

    /// title is the rabbit's joke, if there is one. The body always says plainly what happened.
    func failed(_ message: String, link: String?, title: String? = nil) {
        var info: [String: Any] = [:]
        if let link { info["link"] = link }
        post(title: title ?? "No luck this time", body: message, category: "failed", info: info)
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
