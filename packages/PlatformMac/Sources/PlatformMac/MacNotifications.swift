import AppKit
import UserNotifications
import PlatformServices

final class MacNotifications: NSObject, PlatformNotifications, NSUserNotificationCenterDelegate {
    private let lock = NSLock()
    private var categories: [PlatformNotificationCategory] = []

    weak var delegate: PlatformNotificationsDelegate? {
        didSet {
            guard delegate != nil else {
                return
            }
            if #available(macOS 10.14, *) {
                UNUserNotificationCenter.current().delegate = self
            } else {
                NSUserNotificationCenter.default.delegate = self
            }
        }
    }

    var isSupported: Bool {
        if #available(macOS 10.14, *) {
            return true
        }
        return false
    }

    func setCategories(_ categories: [PlatformNotificationCategory]) {
        lock.lock()
        self.categories = categories
        lock.unlock()
        guard #available(macOS 10.14, *) else {
            return
        }
        let native = categories.map { category -> UNNotificationCategory in
            let actions = category.reply.map { reply in
                [UNTextInputNotificationAction(identifier: reply.identifier, title: reply.title, options: [], textInputButtonTitle: reply.buttonTitle,
                                               textInputPlaceholder: reply.placeholder)]
            } ?? []
            return UNNotificationCategory(identifier: category.identifier, actions: actions, intentIdentifiers: [], options: [])
        }
        UNUserNotificationCenter.current().setNotificationCategories(Set(native))
    }

    func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        guard #available(macOS 10.14, *) else {
            completion(true)
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound], completionHandler: { granted, _ in
            completion(granted)
        })
    }

    func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) {
        guard #available(macOS 10.14, *) else {
            completion(.authorized)
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings(completionHandler: { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                completion(.notDetermined)
            case .denied:
                completion(.denied)
            case .authorized:
                completion(.authorized)
            case .provisional:
                completion(.provisional)
            default:
                completion(.authorized)
            }
        })
    }

    func soundsEnabled(_ completion: @escaping (Bool) -> Void) {
        guard #available(macOS 10.14, *) else {
            completion(true)
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings(completionHandler: { settings in
            completion(settings.soundSetting == .enabled)
        })
    }

    private func hasReply(_ categoryIdentifier: String?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return categories.contains(where: { $0.identifier == categoryIdentifier && $0.reply != nil })
    }

    func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {
        guard #available(macOS 10.14, *) else {
            let notification = NSUserNotification()
            notification.identifier = request.identifier
            notification.title = request.title
            notification.subtitle = request.subtitle
            notification.informativeText = request.body
            notification.soundName = request.soundName == PlatformNotificationRequest.defaultSoundName ? NSUserNotificationDefaultSoundName : request.soundName
            notification.userInfo = request.userInfo
            notification.contentImage = request.imageData.flatMap(NSImage.init(data:))
            notification.hasReplyButton = hasReply(request.categoryIdentifier)
            notification.hasActionButton = request.hasActionButton
            if let title = request.dismissButtonTitle {
                notification.otherButtonTitle = title
            }
            NSUserNotificationCenter.default.deliver(notification)
            completion?(nil)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = request.title
        if let subtitle = request.subtitle {
            content.subtitle = subtitle
        }
        content.body = request.body
        if let soundName = request.soundName {
            content.sound = soundName == PlatformNotificationRequest.defaultSoundName ? .default : UNNotificationSound(named: UNNotificationSoundName(soundName))
        }
        if let threadIdentifier = request.threadIdentifier {
            content.threadIdentifier = threadIdentifier
        }
        if let categoryIdentifier = request.categoryIdentifier {
            content.categoryIdentifier = categoryIdentifier
        }
        if !request.userInfo.isEmpty {
            content.userInfo = request.userInfo
        }
        var attachments: [UNNotificationAttachment] = []
        if let url = request.attachmentURL, let attachment = try? UNNotificationAttachment(identifier: "attachment", url: url, options: nil) {
            attachments.append(attachment)
        }
        if let data = request.imageData, let attachment = MacNotifications.imageAttachment(data) {
            attachments.append(attachment)
        }
        content.attachments = attachments
        let nativeRequest = UNNotificationRequest(identifier: request.identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(nativeRequest, withCompletionHandler: completion)
    }

    @available(macOS 10.14, *)
    private static func imageAttachment(_ data: Data) -> UNNotificationAttachment? {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(ProcessInfo.processInfo.globallyUniqueString, isDirectory: true)
        let name = "image.jpeg"
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
            try data.write(to: url)
            return try UNNotificationAttachment(identifier: name, url: url, options: nil)
        } catch {
            return nil
        }
    }

    static func described(_ identifier: String?, _ userInfo: [AnyHashable: Any]?) -> PlatformDeliveredNotification {
        var info: [String: Any] = [:]
        for (key, value) in userInfo ?? [:] {
            if let key = key as? String {
                info[key] = value
            }
        }
        return PlatformDeliveredNotification(identifier: identifier ?? "", userInfo: info)
    }

    func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        guard #available(macOS 10.14, *) else {
            completion(NSUserNotificationCenter.default.deliveredNotifications.map { MacNotifications.described($0.identifier, $0.userInfo) })
            return
        }
        UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
            completion(notifications.map { MacNotifications.described($0.request.identifier, $0.request.content.userInfo) })
        })
    }

    func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        guard #available(macOS 10.14, *) else {
            completion([])
            return
        }
        UNUserNotificationCenter.current().getPendingNotificationRequests(completionHandler: { requests in
            completion(requests.map { MacNotifications.described($0.identifier, $0.content.userInfo) })
        })
    }

    func removeDelivered(identifiers: [String]) {
        guard #available(macOS 10.14, *) else {
            let remove = Set(identifiers)
            for notification in NSUserNotificationCenter.default.deliveredNotifications where notification.identifier.map(remove.contains) == true {
                NSUserNotificationCenter.default.removeDeliveredNotification(notification)
            }
            return
        }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    func removePending(identifiers: [String]) {
        guard #available(macOS 10.14, *) else {
            return
        }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func userNotificationCenter(_ center: NSUserNotificationCenter, didDeliver notification: NSUserNotification) {
        delegate?.platformNotificationDelivered(MacNotifications.described(notification.identifier, notification.userInfo))
    }

    @objc func userNotificationCenter(_: NSUserNotificationCenter, didDismissAlert notification: NSUserNotification) {
        delegate?.platformNotification(MacNotifications.described(notification.identifier, notification.userInfo), didReceive: .dismissedWithButton)
    }

    func userNotificationCenter(_ center: NSUserNotificationCenter, didActivate notification: NSUserNotification) {
        center.removeDeliveredNotification(notification)
    }
}

@available(macOS 10.14, *)
extension MacNotifications: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.alert, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let notification = MacNotifications.described(response.notification.request.identifier, response.notification.request.content.userInfo)
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            delegate?.platformNotification(notification, didReceive: .opened)
        } else if let text = response as? UNTextInputNotificationResponse {
            delegate?.platformNotification(notification, didReceive: .replied(text.userText))
        }
        completionHandler()
    }
}
