import Foundation
import Localization

enum L {
    enum notification {
        static var inputReply: String { Localization.translate(key: "Notification.Input.Reply", hash: 0x7cd334691b6f3844) }
        static var reply: String { Localization.translate(key: "Notification.Reply", hash: 0xf1f5673486b28818) }
        static var titleReply: String { Localization.translate(key: "Notification.Title.Reply", hash: 0x528579c93f574bab) }
    }
}
