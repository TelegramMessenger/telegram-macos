import Foundation; import PlatformServices
import FoundationUtils
import LoomCore
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import LoomUI
import ChatModeTypes
import InlineStickerLayer
final class PersonalChannelRowItem: PeerInfoButtonRowItem {
    let headerTitle: String
    let headerSubscribers: String?
    let preview: ChatListPreviewText
    let date: String?
    let peer: EnginePeer
    let isLoading: Bool
    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, item: UserInfoPersonalChannel, viewType: PeerInfoViewType, action:@escaping()->Void) {
        self.peer = item.peer
        self.headerTitle = L.peerInfo.personalChannelTitle.uppercased()
        self.headerSubscribers = item.subscribers.map {
            L.peer.statusSubscribers(Int($0)).replacingOccurrences(of: "\($0)", with: $0.formattedWithSeparator)
        }
        self.preview = chatListPreviewText(account: context.account, for: item.message?._asMessage())
        self.isLoading = item.isLoading
        date = item.message.flatMap { DateUtils.string(forMessageListDate: Int32(TimeInterval($0.timestamp) - context.timeDifference)) }
        super.init(initialSize, height: 98, stableId: stableId, viewType: viewType, action: action,
                   inset: PlatformEdgeInsets(top: 29), customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
    }

    override var accessibilityLabel: String? {
        return peer._asPeer().displayTitle
    }
    
    override var accessibilityValue: String? {
        let parts = [spokenPreview, date?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
    
    private var spokenPreview: String {
        let text = NSMutableString(string: preview.text)
        let emoji = preview.marks.filter {
            switch $0.style {
            case .emoji, .icon: return true
            default: return false
            }
        }
        for mark in emoji.sorted(by: { $0.location > $1.location }) {
            text.replaceExactly(in: NSRange(location: mark.location, length: mark.length), with: "")
        }
        var spoken = text as String
        if !emoji.isEmpty {
            spoken = spoken.replacingOccurrences(of: "[ \u{2009}\u{200A}\u{202F}]{2,}", with: " ", options: .regularExpression)
            spoken = spoken.replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
        }
        return spoken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var previewEmoji: [InlineStickerItem] {
        preview.marks.compactMap { mark in
            guard case let .emoji(fileId, original, file) = mark.style else { return nil }
            return InlineStickerItem(source: .attribute(.init(fileId: fileId, file: file, emoji: original)))
        }
    }
}
