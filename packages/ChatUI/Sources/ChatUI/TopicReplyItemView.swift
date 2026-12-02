import Cocoa
import Foundation

struct ChatTopicIconIdentity: Equatable {
    private enum Content: Equatable {
        case custom(Int64, NSColor)
        case generated(String, Int32)
        case general(NSColor)
        case unavailable(Int64)
    }

    private let account: ObjectIdentifier
    private let content: Content

    init(account: AnyObject, fileId: Int64?, title: String?, iconColor: Int32, isGeneral: Bool, generalColor: NSColor, customColor: NSColor, fallbackId: Int64 = 0) {
        self.account = ObjectIdentifier(account)
        if let fileId, fileId != 0 {
            content = .custom(fileId, customColor)
        } else if let title {
            if isGeneral {
                content = .general(generalColor)
            } else {
                content = .generated(String(title.prefix(1)), iconColor)
            }
        } else {
            content = .unavailable(fallbackId)
        }
    }
}
