import Foundation
import TelegramCore
import Postbox
import TelegramTheme
import TelegramUtils
import TelegramContext

extension ServiceTextContext {
    func chatText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var entities: [MessageTextEntity] = []
        switch action {
        case .channelMigratedFromGroup:
            text = ""
        case let .groupCreated(title: title):
            text = groupCreatedServiceText(title: title, authorName: authorName, isChannel: peer.isChannel)
        case .groupMigratedToChannel:
            text = ""
        case .historyCleared:
            text = ""
        case .historyScreenshot:
            text = L.chat.serviceGroupTookScreenshot(authorName)
        case let .messageAutoremoveTimeoutUpdated(seconds, _):
            if seconds > 0 {
                text = L.chat.serviceSecretChatSetTimer1(authorName, autoremoveLocalized(Int(seconds)))
            } else {
                text = L.chat.serviceSecretChatDisabledTimer1(authorName)
            }
        case let .photoUpdated(image: image):
            text = groupPhotoServiceText(image, authorName: authorName, isChannel: peer.isChannel)
        case .pinnedMessageUpdated:
            if !isReplied {
                var authorName:String = ""
                if let displayTitle = message.author?.displayTitle {
                    authorName = displayTitle
                    if accountPeerId == message.author?.id {
                        authorName = L.chat.serviceYou
                    }
                }
                
                var replyMessageText = ""
                for attribute in message.attributes {
                    if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                        replyMessageText = pullText(from: message).string as String
                    }
                }
                text = L.chat.serviceGroupUpdatedPinnedMessage1(authorName, replyMessageText.prefixWithDots(15))
            } else {
                text = L.chat.servicePinnedMessage
            }
        case let .titleUpdated(title: title):
            text = groupTitleServiceText(title: title, authorName: authorName, isChannel: peer.isChannel)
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
            let emoji: String
            var file: TelegramMediaFile?
            switch chatTheme {
            case let .emoticon(value):
                emoji = value
            case let .gift(gift, _):
                for case let .model(_, model, _, _) in gift.unique?.attributes ?? [] {
                    file = model
                    break
                }
                emoji = file == nil ? "" : clown
            }
            text = chatThemeServiceText(emoji: emoji, authorName: authorName, authoredByAccount: authorId == accountPeerId)
            let range = text.nsstring.range(of: clown)
            if range.location != NSNotFound, let file {
                entities.append(.init(range: range.lowerBound ..< range.upperBound, type: .CustomEmoji(stickerPack: nil, fileId: file.fileId.id)))
            }
        case .suggestedProfilePhoto:
            text = suggestedPhotoServiceText(authorName: authorName, authoredByAccount: authorId == accountPeerId)
        case .setChatWallpaper:
            text = chatWallpaperServiceText(authorName: authorName, authoredByAccount: authorId == accountPeerId)
        case .setSameChatWallpaper:
            text = chatWallpaperServiceText(authorName: authorName, authoredByAccount: authorId == accountPeerId, sameWallpaper: true)
        case .suggestedBirthday(_):
            if authorId != accountPeerId {
                text = L.chat.serviceBirthdaySuggestedToYou(authorName)
            } else if let peer = message.peers[message.id.peerId] {
                text = L.chat.serviceBirthdaySuggestedToOther(peer.compactDisplayTitle)
            } else {
                text = ""
            }
        case .copyProtectionToggle(previousValue: _, newValue: let newValue):
            let name = authorId == accountPeerId ? L.chat.serviceYou : authorName
            text = copyProtectionServiceText(authorName: name, sharingDisabled: newValue)
        case .copyProtectionRequest(hasExpired: let hasExpired, previousValue: _, newValue: let newValue):
            let context = MessageTextHooks.shared.currentContext()
            let timestamp = context?.timestamp ?? Int32(Date().timeIntervalSince1970)
            
            let expirePeriod = context?.appConfiguration.getGeneralValue("no_forwards_request_expire_period", orElse: 86400) ?? 86400
            
            let isTimedOut = message.timestamp + expirePeriod < timestamp
            if hasExpired || isTimedOut {
                text = L.chatService.copyProtectionRequestExpired
            } else {
                let name = authorId == accountPeerId ? L.chat.serviceYou : authorName
                if newValue {
                    text = L.chatService.copyProtectionWouldLikeDisable(name)
                } else {
                    text = L.chatService.copyProtectionWouldLikeEnable(name)
                }
            }
        default:
            break
        }
        return (text, entities)
    }
}

func groupCreatedServiceText(title: String, authorName: String, isChannel: Bool) -> String {
    return isChannel ? L.chatService.channelCreated : L.chat.serviceGroupCreated1(authorName, title)
}

func groupPhotoServiceText(_ image: TelegramMediaImage?, authorName: String, isChannel: Bool) -> String {
    guard let image else {
        return isChannel ? L.chat.serviceChannelRemovedPhoto : L.chat.serviceGroupRemovedPhoto(authorName)
    }
    if image.videoRepresentations.isEmpty {
        return isChannel ? L.chat.serviceChannelUpdatedPhoto : L.chat.serviceGroupUpdatedPhoto(authorName)
    }
    return isChannel ? L.chat.serviceChannelUpdatedVideo : L.chat.serviceGroupUpdatedVideo(authorName)
}

func groupTitleServiceText(title: String, authorName: String, isChannel: Bool) -> String {
    return isChannel ? L.chat.serviceChannelUpdatedTitle(title) : L.chat.serviceGroupUpdatedTitle1(authorName, title)
}

func chatThemeServiceText(emoji: String, authorName: String, authoredByAccount: Bool, insert: (String) -> String = { $0 }) -> String {
    if authoredByAccount {
        return emoji.isEmpty ? L.chat.serviceDisabledThemeYou : L.chat.serviceUpdateThemeYou(insert(emoji))
    }
    return emoji.isEmpty ? L.chat.serviceDisabledTheme(insert(authorName)) : L.chat.serviceUpdateTheme(insert(authorName), insert(emoji))
}

func suggestedPhotoServiceText(authorName: String, authoredByAccount: Bool) -> String {
    return authoredByAccount ? L.chat.serviceYouSuggestedPhoto : L.chat.serviceSuggestedPhoto(authorName)
}

func chatWallpaperServiceText(authorName: String, authoredByAccount: Bool, sameWallpaper: Bool = false, forBothPeerName: String? = nil) -> String {
    if authoredByAccount {
        if sameWallpaper { return L.chatService.youChangedToSameWallpaper }
        if let forBothPeerName { return L.chatService.youChangedWallpaperBoth(forBothPeerName) }
        return L.chatService.youChangedWallpaper
    }
    return sameWallpaper ? L.chatService.changedToSameWallpaper(authorName) : L.chatService.changedWallpaper(authorName)
}

func copyProtectionServiceText(authorName: String, sharingDisabled: Bool) -> String {
    return sharingDisabled ? L.chatService.copyProtectionSharingDisabled(authorName) : L.chatService.copyProtectionSharingEnabled(authorName)
}
