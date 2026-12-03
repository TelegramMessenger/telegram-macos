import Cocoa
import TelegramCore
import TGCurrencyFormatter
import Postbox
import LoomNative
import SwiftSignalKit
import CurrencyFormat
import ColorPalette
import InputView
import Localization
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import MessageUtils
import TelegramContext
import SecureIdUtils
import InlineStickerLayer

extension ServiceTextContext {
    func chatText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var entities: [MessageTextEntity] = []
        switch action {
        case .channelMigratedFromGroup:
            text = ""
        case let .groupCreated(title: title):
            if peer.isChannel {
                text = L.chatService.channelCreated
            } else {
                text = L.chat.serviceGroupCreated1(authorName, title)
            }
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
            if let image = image {
                if image.videoRepresentations.isEmpty {
                    text = peer.isChannel ? L.chat.serviceChannelUpdatedPhoto : L.chat.serviceGroupUpdatedPhoto(authorName)
                } else {
                    text = peer.isChannel ? L.chat.serviceChannelUpdatedVideo : L.chat.serviceGroupUpdatedVideo(authorName)
                }
            } else {
                text = peer.isChannel ? L.chat.serviceChannelRemovedPhoto : L.chat.serviceGroupRemovedPhoto(authorName)
            }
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
            text = peer.isChannel ? L.chat.serviceChannelUpdatedTitle(title) : L.chat.serviceGroupUpdatedTitle1(authorName, title)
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
            
            var emoji: String = ""
            var file: TelegramMediaFile? = nil
            switch chatTheme {
            case let .emoticon(emoticon):
                emoji = emoticon
            case let .gift(starGift, _):
                if case let .unique(uniqueGift) = starGift {
                    for attribute in uniqueGift.attributes {
                        if case let .model(_, fileValue, _, _) = attribute {
                            file = fileValue
                            emoji = clown
                            break
                        }
                    }
                }
            }
            
            if authorId == accountPeerId {
                if emoji.isEmpty {
                    text = L.chat.serviceDisabledThemeYou
                } else {
                    text = L.chat.serviceUpdateThemeYou(emoji)
                }
            } else {
                if emoji.isEmpty {
                    text = L.chat.serviceDisabledTheme(authorName)
                } else {
                    text = L.chat.serviceUpdateTheme(authorName, emoji)
                }
            }
            let range = text.nsstring.range(of: clown)
            if range.location != NSNotFound, let file {
                entities.append(.init(range: range.lowerBound ..< range.upperBound, type: .CustomEmoji(stickerPack: nil, fileId: file.fileId.id)))
            }
        case .suggestedProfilePhoto:
            if authorId == accountPeerId {
                text = L.chat.serviceYouSuggestedPhoto
            } else {
                text = L.chat.serviceSuggestedPhoto(authorName)
            }
        case .setChatWallpaper:
            if authorId == accountPeerId {
                text = L.chatService.youChangedWallpaper
            } else {
                text = L.chatService.changedWallpaper(authorName)
            }
        case .setSameChatWallpaper:
            if authorId == accountPeerId {
                text = L.chatService.youChangedToSameWallpaper
            } else {
                text = L.chatService.changedToSameWallpaper(authorName)
            }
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
            if newValue {
                text = L.chatService.copyProtectionSharingDisabled(name)
            } else {
                text = L.chatService.copyProtectionSharingEnabled(name)
            }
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
