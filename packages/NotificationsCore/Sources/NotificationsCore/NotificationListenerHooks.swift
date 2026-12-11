import AppKit
import TelegramCore

public struct NotificationListenerHooks {
    let isKeyWindow: (AccountRecordId) -> Bool?
    let deliver: (NSUserNotification) -> Void

    private static var installed: Self?

    static var shared: Self {
        guard let installed else {
            preconditionFailure("Install notification listener hooks before creating a listener")
        }
        return installed
    }

    public init(isKeyWindow: @escaping (AccountRecordId) -> Bool?, deliver: @escaping (NSUserNotification) -> Void) {
        self.isKeyWindow = isKeyWindow
        self.deliver = deliver
    }

    public static func install(_ hooks: Self) {
        installed = hooks
    }
}
