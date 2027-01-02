import Foundation; import PlatformServices
import FoundationUtils
import InputView
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatModeTypes
import InlineText
final class PersonalChannelRowItem: PeerInfoRowItem {
    let subscribers: Int32?
    let preview: ChatListPreviewText
    let date: String?
    let peer: EnginePeer
    let isLoading: Bool
    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, item: UserInfoPersonalChannel, viewType: PeerInfoViewType, action:@escaping()->Void) {
        self.peer = item.peer
        self.subscribers = item.subscribers
        self.preview = chatListPreviewText(context: context, for: item.message?._asMessage())
        self.isLoading = item.isLoading
        date = item.message.flatMap { DateUtils.string(forMessageListDate: Int32(TimeInterval($0.timestamp) - context.timeDifference)) }
        super.init(initialSize, height: 98, stableId: stableId, viewType: viewType, cardLayout: PeerInfoCardAppearance.cardLayout, action: action,
                   inset: PlatformEdgeInsets(top: 29))
    }

    var spokenPreview: String {
        SpokenText.spokenText(preview.text, embedded: preview.marks.compactMap { mark -> (range: NSRange, spoken: String?)? in
            switch mark.style {
            case .emoji, .icon: return (NSRange(location: mark.location, length: mark.length), nil)
            default: return nil
            }
        })
    }

    var previewEmoji: [InlineStickerItem] {
        preview.marks.compactMap { mark in
            guard case let .emoji(fileId, original, file) = mark.style else { return nil }
            return InlineStickerItem(source: .attribute(.init(fileId: fileId, file: file, emoji: original)))
        }
    }
}
