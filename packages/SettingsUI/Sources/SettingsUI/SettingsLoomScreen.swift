import InputDataUI
import SwiftSignalKit
import TelegramContext

public func settingsLoomScreen(_ id: String) -> LoomScreenSource { .bundled(id: id, bundle: .module) }

public enum NotificationAuthorizationStatus: Int {
    case notDetermined = 0
    case denied = 1
    case authorized = 2
    case provisional = 3
}

public extension AppAction where Input == Void, Output == Void {
    static var hiddenChatsLeave: Self { .init("hiddenChats.leave") }
}

public extension AppAction where Input == Void, Output == Signal<NotificationAuthorizationStatus, NoError> {
    static var notificationAuthorizationStatus: Self { .init("notifications.authorizationStatus") }
}
