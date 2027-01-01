import ChatCore
import Foundation
import LoomApp; import LoomUI
import TelegramCore
import ChatModeTypes
import Strings
import TelegramContext
import TelegramMedia
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func chatText(_ action: TelegramMediaActionType) {
        let author = Value.string(authorName)
        let channel = Value.bool(peer.isChannel)
        let byAccount = Value.bool(authorId == context.peerId)
        switch action {
        case let .photoUpdated(image):
            append(ChatServicePresentation.resolve("photo", [
                "author": author, "channel": channel,
                "hasImage": .bool(image != nil), "hasVideo": .bool(image?.videoRepresentations.isEmpty == false)
            ]))
            if image != nil {
                let size = ChatServicePayloads.photoSize
                imageArguments = TransformImageArguments(corners: LoomImageOptions(radius: 10), imageSize: size, boundingSize: size)
            }
        case let .titleUpdated(title):
            append(ChatServicePresentation.resolve("title", ["title": .string(title), "author": author, "channel": channel]))
        case let .customText(text, _, _):
            if ChatServicePresentation.resolve("customText", ["text": .string(text)])?.isTruthy == true {
                suggestPostHeader = .init(suggestedPost: text, senderName: isIncoming ? authorName : nil)
            } else {
                composer.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
            }
        case .pinnedMessageUpdated:
            let reply = message.attributes.reversed().lazy.compactMap { [message] attribute in
                (attribute as? ReplyMessageAttribute).flatMap { attr in
                    message.associatedMessages[attr.messageId].map { (id: attr.messageId, message: $0) }
                }
            }.first
            let replyText = reply.map { pullText(from: $0.message).string as String } ?? ""
            let restricted = reply?.message.restrictedText(context.contentSettings)
            append(ChatServicePresentation.resolve("pinned", [
                "author": author, "text": .string(replyText), "restricted": restricted.map(Value.string) ?? .null
            ])) { _, range in
                let pinnedId = reply?.id
                composer.add(link: inAppLink.callback("", { [weak chatInteraction] _ in
                    if let pinnedId {
                        chatInteraction?.focusMessageId(nil, .init(messageId: pinnedId, string: nil), .CenterEmpty)
                    }
                }), for: range, color: grayTextColor)
                composer.setFont(LoomFont.medium(theme.fontSize), range: range)
            }
        case .channelMigratedFromGroup, .groupMigratedToChannel:
            append(ChatServicePresentation.resolve("migrated"))
        case let .messageAutoremoveTimeoutUpdated(seconds, autoSourcePeerId):
            append(ChatServicePresentation.resolve("timer", [
                "author": author, "byAccount": byAccount, "hasAuthor": .bool(authorId != nil),
                "group": .bool(peer.isGroup || peer.isSupergroup), "channel": channel,
                "seconds": .int(Int(seconds)), "global": .bool(autoSourcePeerId == authorId)
            ]))
        case .historyScreenshot:
            append(ChatServicePresentation.resolve("screenshot", ["author": author]))
        case let .geoProximityReached(fromId, toId, distance):
            let from = message.peers[fromId]?.displayTitle ?? ""
            let to = message.peers[toId]?.displayTitle ?? ""
            append(ChatServicePresentation.resolve("proximity", [
                "from": .string(from), "to": .string(to),
                "fromAccount": .bool(fromId == context.peerId), "toAccount": .bool(toId == context.peerId),
                "distance": .string(stringForDistance(distance: Double(distance)))
            ]), people: [fromId, toId])
        case let .setChatTheme(chatTheme):
            switch chatTheme {
            case let .gift(gift, _):
                if let unique = gift.unique, let caption = ChatServicePresentation.text("giftTheme", [
                    "author": author, "incoming": .bool(isIncoming),
                    "title": .string(unique.title), "number": .int(Int(unique.number))
                ]) {
                    setThemeData = .init(text: caption, gift: unique)
                }
            case let .emoticon(emoji):
                append(ChatServicePresentation.resolve("theme", ["byAccount": byAccount, "author": author, "emoji": .string(emoji)])) { _, range in
                    composer.add(link: inAppLink.callback("", { [weak chatInteraction] _ in
                        chatInteraction?.setupChatThemes()
                    }), for: range, color: linkColor)
                }
            }
        case let .suggestedProfilePhoto(image):
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            let text = ChatServicePresentation.resolve("suggestedPhoto", [
                "author": author, "byAccount": byAccount, "peer": .string(peerName), "hasImage": .bool(image != nil)
            ])
            if let image {
                suggestPhotoData = .init(text: ChatServicePresentation.plain(text) ?? "", isIncoming: !byAccount.isTruthy, image: image)
            } else {
                append(text)
            }
        case let .setChatWallpaper(wallpaper, forBoth):
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            append(ChatServicePresentation.resolve("wallpaper", [
                "author": author, "byAccount": byAccount, "same": .bool(false), "forBoth": .bool(forBoth), "peer": .string(peerName)
            ]))
            wallpaperData = .init(wallpaper: wallpaper.uiWallpaper(nil), isIncoming: !byAccount.isTruthy, installed: entry.additionalData.cachedData?.wallpaper)
        case .setSameChatWallpaper:
            append(ChatServicePresentation.resolve("wallpaper", [
                "author": author, "byAccount": byAccount, "same": .bool(true), "forBoth": .bool(false)
            ]))
        case .copyProtectionToggle, .copyProtectionRequest:
            guard let plan = ChatServicePresentation.sharing(action, in: message, by: authorName, byAccount: authorId == context.peerId, context: context) else { return }
            if case let .bool(disables)? = plan["request"] { sharingRequest = disables }
            append(plan["details"]?.asList == nil ? plan["text"] : plan["details"])
        default:
            break
        }
    }
}
