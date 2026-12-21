import Foundation
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramMedia

enum ChatListLockdownPreview {
    static func text(_ text: ChatListPreviewText, message: Message?, draft: EngineChatList.Draft? = nil, restricts: (Message) -> Bool = LockdownContentPolicy.restricts) -> ChatListPreviewText {
        if let draft, !draft.text.isEmpty {
            return text
        }
        guard let message, restricts(message) else {
            return text
        }
        return removingRemoteEmoji(from: text)
    }

    static func removingRemoteEmoji(from text: ChatListPreviewText) -> ChatListPreviewText {
        let remote = text.marks.compactMap { mark -> (range: NSRange, text: String)? in
            guard case let .emoji(_, original, _) = mark.style, !mark.style.isLocalEmoji else { return nil }
            let isPlaceholder = original.hasPrefix("~~") && original.hasSuffix("~~")
            return (NSRange(location: mark.location, length: mark.length), isPlaceholder ? "\u{2026}" : original)
        }.sorted { $0.range.location > $1.range.location }
        guard !remote.isEmpty else {
            return text
        }
        var result = text
        for item in remote {
            result.replace(item.range, with: item.text, keeping: { mark in
                guard case .emoji = mark.style else { return true }
                return false
            })
        }
        return result
    }
}
