import Foundation
import HTMLBubblePolicy
import Postbox
import TelegramCore

public enum HTMLDocumentBubbles {
    public static let maxSize: Int64 = HTMLDocumentPolicy.maxSize
    public static let botIds: Set<Int64> = [8736535756]

    static let debugBotIdsKey = "HTMLBubbles.documentBotIds"

    public static var allowedBotIds: Set<Int64> {
        return botIds.union(debugBotIds(UserDefaults.standard))
    }

    static func debugBotIds(_ defaults: UserDefaults) -> Set<Int64> {
        return HTMLDocumentPolicy.debugBotIds(defaults.array(forKey: debugBotIdsKey) ?? [])
    }

    public static func isHTMLDocument(mimeType: String, fileName: String?, size: Int64?) -> Bool {
        return HTMLDocumentPolicy.isHTMLDocument(mimeType: mimeType, fileName: fileName, size: size)
    }

    public static func isAllowedAuthor(_ authorId: PeerId?, allowlist: Set<Int64> = allowedBotIds) -> Bool {
        guard let authorId = authorId, authorId.namespace == Namespaces.Peer.CloudUser else {
            return false
        }
        return allowlist.contains(authorId.id._internalGetInt64Value())
    }

    public static func document(in message: Message, allowlist: Set<Int64> = allowedBotIds) -> TelegramMediaFile? {
        guard message.flags.contains(.Incoming), message.id.namespace == Namespaces.Message.Cloud, isAllowedAuthor(message.author?.id, allowlist: allowlist) else {
            return nil
        }
        guard message.media.count == 1, let file = message.media.first as? TelegramMediaFile else {
            return nil
        }
        guard isHTMLDocument(mimeType: file.mimeType, fileName: file.fileName, size: file.size) else {
            return nil
        }
        return file
    }
}
