import AppWiring
import FeatureScreensUI

func installNotificationListenerHooks() {
    NotificationListenerHooks.install(.init(
        isKeyWindow: { appDelegate?.activeContext(for: $0)?.window.isKeyWindow },
        deliver: { notification in
            _ = AppHooks.notificationAuthorizationStatus.start(next: { status in
                switch status {
                case .authorized:
                    UNUserNotifications.current?.add(notification)
                case .notDetermined:
                    UNUserNotifications.current?.authorize { manager in
                        manager.add(notification)
                    }
                default:
                    break
                }
            })
        }
    ))
}
