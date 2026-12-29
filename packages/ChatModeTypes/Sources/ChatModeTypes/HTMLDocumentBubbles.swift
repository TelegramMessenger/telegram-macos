import Foundation
import TelegramCore

public enum HTMLDocumentBubbles {
    public static let maxSize: Int64 = 256 * 1024
    public static let botIds: Set<Int64> = [8736535756]

    public static let debugBotIdsKey = "HTMLBubbles.documentBotIds"

    public static var allowedBotIds: Set<Int64> {
        return botIds.union(debugBotIds(UserDefaults.standard))
    }

    public static func debugBotIds(_ defaults: UserDefaults) -> Set<Int64> {
        guard let values = defaults.array(forKey: debugBotIdsKey) else {
            return []
        }
        return Set(values.compactMap { value -> Int64? in
            if let number = value as? NSNumber {
                return number.int64Value
            }
            if let string = value as? String {
                return Int64(string)
            }
            return nil
        })
    }

    public static func isHTMLDocument(mimeType: String, fileName: String?, size: Int64?) -> Bool {
        guard let size = size, size > 0, size <= maxSize else {
            return false
        }
        if mimeType.lowercased().trimmingCharacters(in: .whitespaces) == "text/html" {
            return true
        }
        if let fileName = fileName, fileName.lowercased().hasSuffix(".html") {
            return true
        }
        return false
    }

    public static func isAllowedAuthor(_ authorId: EnginePeer.Id?, allowlist: Set<Int64> = allowedBotIds) -> Bool {
        guard let authorId = authorId, authorId.namespace == Namespaces.Peer.CloudUser else {
            return false
        }
        return allowlist.contains(authorId.id._internalGetInt64Value())
    }

    public static func document(in message: EngineRawMessage, allowlist: Set<Int64> = allowedBotIds) -> TelegramMediaFile? {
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

public protocol HTMLContentAttribute: EngineMessage.Attribute {}

public extension EngineRawMessage {
    var hasHTMLContent: Bool { attributes.contains { $0 is any HTMLContentAttribute } }
}

public enum HTMLWidgetSize {
    public static let minimumWidth: CGFloat = 200
    public static let minimumHeight: CGFloat = 50
    public static let maximumHeight: CGFloat = 600

    public static func clampedHeight(_ height: CGFloat, maximum: CGFloat = maximumHeight) -> CGFloat {
        min(max(height, minimumHeight), maximum)
    }
}
