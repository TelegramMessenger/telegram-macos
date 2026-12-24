import TelegramCore
import Postbox
import FoundationUtils
import ChatInputText
import TelegramTheme
import TelegramUtils
import TelegramMediaImages

public let chatListServiceInk = "chatListService"

func chatListMediaLabelLength(_ text: String, caption: String) -> Int {
    if caption.isEmpty { return text.utf16.count }
    guard text != caption, text.hasSuffix(caption) else { return 0 }
    return text.utf16.count - caption.utf16.count
}

public extension ChatListPreviewText {
    static func iconEmoji(_ name: String) -> TextInputTextCustomEmojiAttribute {
        let file = TelegramMediaFile(fileId: .init(namespace: 0, id: arc4random64()), partialReference: nil, resource: LocalBundleResource(name: name, ext: "", color: theme.chatList.grayTextColor, resize: false), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [], alternativeRepresentations: [])
        return TextInputTextCustomEmojiAttribute(collectionId: nil, fileId: file.fileId.id, file: file, emoji: clown)
    }
}
