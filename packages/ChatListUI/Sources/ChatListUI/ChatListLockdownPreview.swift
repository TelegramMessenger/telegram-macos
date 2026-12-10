import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import InputView
import InlineStickerLayer
import TelegramMediaResources
import TelegramMediaUtils

enum ChatListLockdownPreview {
    static func text(_ text: NSAttributedString, message: Message?, draft: EngineChatList.Draft? = nil, restricts: (Message) -> Bool = LockdownContentPolicy.restricts) -> NSAttributedString {
        if let draft, !draft.text.isEmpty {
            return text
        }
        guard let message, restricts(message) else {
            return text
        }
        return removingRemoteEmoji(from: text)
    }

    static func removingRemoteEmoji(from text: NSAttributedString) -> NSAttributedString {
        var remote: [(range: NSRange, text: String)] = []
        text.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
            guard let item = value as? InlineStickerItem, case let .attribute(emoji) = item.source, !isLocal(emoji) else { return }
            remote.append((range, originalText(of: emoji)))
        }
        guard !remote.isEmpty else {
            return text
        }
        let result = NSMutableAttributedString(attributedString: text)
        for item in remote.reversed() {
            var attributes = result.attributes(at: item.range.location, effectiveRange: nil)
            attributes.removeValue(forKey: TextInputAttributes.embedded)
            result.replaceCharacters(in: item.range, with: NSAttributedString(string: item.text, attributes: attributes))
        }
        return result
    }

    private static func originalText(of emoji: TextInputTextCustomEmojiAttribute) -> String {
        let isPlaceholder = emoji.emoji.hasPrefix("~~") && emoji.emoji.hasSuffix("~~")
        return isPlaceholder ? "\u{2026}" : emoji.emoji
    }

    private static func isLocal(_ emoji: TextInputTextCustomEmojiAttribute) -> Bool {
        guard let resource = emoji.file?.resource else { return false }
        return resource is LocalBundleResource || resource is ForumTopicIconResource
    }
}
