import Foundation
import LoomCore
import TelegramCore
import TelegramUtils

extension ServiceTextContext {
    func chatText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        let facts: [String: Value] = ["author": .string(authorName), "byAccount": .bool(authorId == accountPeerId), "channel": .bool(peer.isChannel)]
        switch action {
        case .channelMigratedFromGroup, .groupMigratedToChannel:
            text = L.chat.serviceGroupMigratedToSupergroup
        case .historyCleared:
            text = ""
        case .historyScreenshot:
            text = L.chat.serviceGroupTookScreenshot(authorName)
        case let .messageAutoremoveTimeoutUpdated(seconds, autoSourcePeerId):
            guard let authorId else { break }
            text = autoDeleteServiceText(seconds: seconds, authorName: authorName, authoredByAccount: authorId == accountPeerId,
                                         isGroup: peer.isGroup || peer.isSupergroup, isChannel: peer.isChannel, forAllChats: autoSourcePeerId == authorId)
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
        case .unknown:
            break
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
                text = chatThemeServiceText(emoji: emoji, authorName: authorName, authoredByAccount: authorId == accountPeerId)
            case let .gift(gift, _):
                guard let gift = gift.unique else { break }
                let title = "\(gift.title) #\(gift.number)"
                text = authorId == accountPeerId ? L.chat.themeSelfSet(title) : L.chat.themeOtherSet(authorName, title)
            }
        case .suggestedProfilePhoto:
            text = ChatServicePresentation.text("suggestedPhoto", facts) ?? ""
        case let .setChatWallpaper(_, forBoth):
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            text = ChatServicePresentation.text("wallpaper", facts.merging(["forBoth": .bool(forBoth), "peer": .string(peerName)]) { $1 }) ?? ""
        case .setSameChatWallpaper:
            text = ChatServicePresentation.text("wallpaper", facts.merging(["same": true]) { $1 }) ?? ""
        case .suggestedBirthday(_):
            if authorId != accountPeerId {
                text = L.chat.serviceBirthdaySuggestedToYou(authorName)
            } else if let peer = message.peers[message.id.peerId] {
                text = L.chat.serviceBirthdaySuggestedToOther(peer.compactDisplayTitle)
            } else {
                text = ""
            }
        case .copyProtectionToggle, .copyProtectionRequest:
            text = ChatServicePresentation.sharing(action, in: message, by: authorName, byAccount: authorId == accountPeerId, context: context)?["text"]?.asString ?? ""
        default:
            break
        }
        return (text, [])
    }
}

func chatThemeServiceText(emoji: String, authorName: String, authoredByAccount: Bool) -> String {
    if authoredByAccount {
        return emoji.isEmpty ? L.chat.serviceDisabledThemeYou : L.chat.serviceUpdateThemeYou(emoji)
    }
    return emoji.isEmpty ? L.chat.serviceDisabledTheme(authorName) : L.chat.serviceUpdateTheme(authorName, emoji)
}

func autoDeleteServiceText(seconds: Int32, authorName: String, authoredByAccount: Bool, isGroup: Bool, isChannel: Bool, forAllChats: Bool) -> String {
    let duration = seconds > 0 ? autoremoveLocalized(Int(seconds)) : nil
    if authoredByAccount {
        guard let duration else { return L.chat.serviceSecretChatDisabledTimerSelf1 }
        return forAllChats ? L.chat.autoremoveTimerSetUserGlobalYou(duration) : L.chat.serviceSecretChatSetTimerSelf1(duration)
    }
    if isGroup {
        return duration.map { L.chat.serviceGroupSetTimer($0) } ?? L.chat.serviceGroupDisabledTimer
    }
    if isChannel {
        return duration.map { L.chat.serviceChannelSetTimer($0) } ?? L.chat.serviceChannelDisabledTimer
    }
    guard let duration else { return L.chat.serviceSecretChatDisabledTimer1(authorName) }
    return forAllChats ? L.chat.autoremoveTimerSetUserGlobal(authorName, duration) : L.chat.serviceSecretChatSetTimer1(authorName, duration)
}
