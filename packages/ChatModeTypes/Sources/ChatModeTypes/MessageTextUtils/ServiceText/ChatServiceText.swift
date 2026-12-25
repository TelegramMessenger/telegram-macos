import Foundation
import TelegramCore
import Postbox
import TelegramTheme
import TelegramUtils
import TelegramContext

extension ServiceTextContext {
    func chatText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        switch action {
        case .channelMigratedFromGroup, .groupMigratedToChannel:
            text = L.chat.serviceGroupMigratedToSupergroup
        case let .groupCreated(title: title):
            text = groupCreatedServiceText(title: title, authorName: authorName, isChannel: peer.isChannel)
        case .historyCleared:
            text = ""
        case .historyScreenshot:
            text = L.chat.serviceGroupTookScreenshot(authorName)
        case let .messageAutoremoveTimeoutUpdated(seconds, autoSourcePeerId):
            guard let authorId else { break }
            text = autoDeleteServiceText(seconds: seconds, authorName: authorName, authoredByAccount: authorId == accountPeerId,
                                         isGroup: peer.isGroup || peer.isSupergroup, isChannel: peer.isChannel, forAllChats: autoSourcePeerId == authorId)
        case let .photoUpdated(image: image):
            text = groupPhotoServiceText(image, authorName: authorName, isChannel: peer.isChannel)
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
            switch chatTheme {
            case let .emoticon(emoji):
                text = chatThemeServiceText(emoji: emoji, authorName: authorName, authoredByAccount: authorId == accountPeerId)
            case let .gift(gift, _):
                guard let gift = gift.unique else { break }
                let title = "\(gift.title) #\(gift.number)"
                text = authorId == accountPeerId ? L.chat.themeSelfSet(title) : L.chat.themeOtherSet(authorName, title)
            }
        case .suggestedProfilePhoto:
            text = suggestedPhotoServiceText(authorName: authorName, authoredByAccount: authorId == accountPeerId)
        case let .setChatWallpaper(_, forBoth):
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            text = chatWallpaperServiceText(authorName: authorName, authoredByAccount: authorId == accountPeerId, forBothPeerName: forBoth ? peerName : nil)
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
        return (text, [])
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
