import FeatureScreensUI
import PlatformMac

func installNotificationListenerHooks() {
    NotificationListener.makeBitmap = { MacBitmap($0) }
    NotificationListenerHooks.install(.init(
        isKeyWindow: { appDelegate?.activeContext(for: $0)?.window.isKeyWindow },
        deliver: { notification in
            _ = UNUserNotifications.authorizationStatus.start(next: { status in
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
