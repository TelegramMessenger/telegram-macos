import Foundation
import LoomApp
import TelegramCore
import TelegramUtils

extension ServiceTextContext {
    func chatText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var facts: [String: Value] = ["author": .string(authorName), "byAccount": .bool(authorId == accountPeerId), "channel": .bool(peer.isChannel), "plain": true]
        switch action {
        case .channelMigratedFromGroup, .groupMigratedToChannel:
            text = L.chat.serviceGroupMigratedToSupergroup
        case .historyScreenshot:
            text = L.chat.serviceGroupTookScreenshot(authorName)
        case let .messageAutoremoveTimeoutUpdated(seconds, autoSourcePeerId):
            facts["seconds"] = .int(Int(seconds))
            facts["hasAuthor"] = .bool(authorId != nil)
            facts["group"] = .bool(peer.isGroup || peer.isSupergroup)
            facts["global"] = .bool(autoSourcePeerId == authorId)
            text = ChatServicePresentation.text("timer", facts) ?? ""
        case let .photoUpdated(image: image):
            let hasVideo = image?.videoRepresentations.isEmpty == false
            text = ChatServicePresentation.text("photo", facts.merging(["hasImage": .bool(image != nil), "hasVideo": .bool(hasVideo)]) { $1 }) ?? ""
        case .pinnedMessageUpdated:
            if !isReplied {
                var replyMessageText = ""
                for attribute in message.attributes {
                    if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                        replyMessageText = message.restrictedText(context?.contentSettings) ?? pullText(from: message).string as String
                    }
                }
                text = L.chat.serviceGroupUpdatedPinnedMessage1(authorName, replyMessageText.prefixWithDots(15))
            } else {
                text = L.chat.servicePinnedMessage
            }
        case let .titleUpdated(title: title):
            text = ChatServicePresentation.text("title", facts.merging(["title": .string(title)]) { $1 }) ?? ""
        case .customText(let value, _, _):
            text = value
        case let .geoProximityReached(fromId, toId, distance):
            let distanceString = stringForDistance(distance: Double(distance))
            if toId == accountPeerId {
                text = L.notification.proximityReachedYou1(message.peers[fromId]?.displayTitle ?? "", distanceString)
            } else if fromId == accountPeerId {
                text = L.notification.proximityYouReached1(message.peers[toId]?.displayTitle ?? "", distanceString)
            } else {
                text = L.notification.proximityReached1(message.peers[fromId]?.displayTitle ?? "", distanceString, message.peers[toId]?.displayTitle ?? "")
            }
        case let .setChatTheme(chatTheme):
            switch chatTheme {
            case let .emoticon(emoji):
                text = ChatServicePresentation.text("theme", facts.merging(["emoji": .string(emoji)]) { $1 }) ?? ""
            case let .gift(gift, _):
                guard let gift = gift.unique else { break }
                text = ChatServicePresentation.text("giftTheme", ["author": .string(authorName), "incoming": .bool(authorId != accountPeerId),
                                                                  "title": .string(gift.title), "number": .int(Int(gift.number)), "plain": true]) ?? ""
            }
        case .suggestedProfilePhoto:
            text = ChatServicePresentation.text("suggestedPhoto", facts) ?? ""
        case let .setChatWallpaper(_, forBoth):
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            text = ChatServicePresentation.text("wallpaper", facts.merging(["forBoth": .bool(forBoth), "peer": .string(peerName)]) { $1 }) ?? ""
        case .setSameChatWallpaper:
            text = ChatServicePresentation.text("wallpaper", facts.merging(["same": true]) { $1 }) ?? ""
        case .suggestedBirthday:
            text = ChatServicePresentation.text("suggestedBirthday", facts.merging(["peer": .string(message.peers[message.id.peerId]?.compactDisplayTitle ?? "")]) { $1 }) ?? ""
        case .copyProtectionToggle, .copyProtectionRequest:
            text = ChatServicePresentation.plain(ChatServicePresentation.sharing(action, in: message, by: authorName, byAccount: authorId == accountPeerId, context: context, plain: true)?["text"]) ?? ""
        default:
            break
        }
        return (text, [])
    }
}
