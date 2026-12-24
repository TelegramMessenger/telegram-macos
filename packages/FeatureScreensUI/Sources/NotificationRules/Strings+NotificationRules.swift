import Foundation
import Localization

enum L {
    enum notification {
        static func contactReacted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.Contact.Reacted", hash: 0xef8f49a6e50481b3, [p1, p2]) }
        static func groupReacted(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Notification.Group.Reacted", hash: 0x085eb2ffdb02176a, [p1, p2, p3]) }
        static var lockedPreview: String { Localization.translate(key: "Notification.LockedPreview", hash: 0xc26ee4289cb97b3b) }
        static var markAsRead: String { Localization.translate(key: "Notification.MarkAsRead", hash: 0xa58fbbd116e0ccb9) }
        static var reactionHidden: String { Localization.translate(key: "Notification.Reaction.Hidden", hash: 0x975dcf72da0821c4) }
        static var reminder: String { Localization.translate(key: "Notification.Reminder", hash: 0xf2cea445bd12a53b) }
        static var storyHidden: String { Localization.translate(key: "Notification.Story.Hidden", hash: 0x274be98f5517acbc) }
        static var storyPosted: String { Localization.translate(key: "Notification.Story.Posted", hash: 0xe653f5e8a150e1ef) }
    }
}
