import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import ThemeSettings
import Localization
import MessageTextUtils
import MessageUtils
import Strings
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import InlineStickerLayer

extension ChatServiceContent {
    mutating func chatText(_ action: TelegramMediaActionType) {
        let message = self.message
        let peer = self.peer
        let chatInteraction = self.chatInteraction
        let context = self.context
        let entry = self.entry
        let theme = self.theme
        let linkColor = self.linkColor
        let grayTextColor = self.grayTextColor
        let authorId = self.authorId
        let authorName = self.authorName
        let isIncoming = self.isIncoming
        let nameColor = self.nameColor
        let attributedString = self.attributedString
        switch action {
        case let .groupCreated(title: title):
            if !peer.isChannel {
                appendLinkingAuthor(L.chat.serviceGroupCreated1(authorName, title), color: grayTextColor, font: .normal(theme.fontSize))
            } else {
                let _ =  attributedString.append(string: L.chatService.channelCreated, color: grayTextColor, font: .normal(theme.fontSize))
            }
        case let .photoUpdated(image):
            if let image = image {
                
                let text: String
                if image.videoRepresentations.isEmpty {
                    text = peer.isChannel ? L.chat.serviceChannelUpdatedPhoto : L.chat.serviceGroupUpdatedPhoto(authorName)
                } else {
                    text = peer.isChannel ? L.chat.serviceChannelUpdatedVideo : L.chat.serviceGroupUpdatedVideo(authorName)
                }
                
                let _ =  attributedString.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
                let size = ChatServicePayloads.photoSize
                imageArguments = TransformImageArguments(corners: ImageCorners(radius: 10), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
            } else {
                let _ =  attributedString.append(string: peer.isChannel ? L.chat.serviceChannelRemovedPhoto : L.chat.serviceGroupRemovedPhoto(authorName), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                
            }
            linkAuthorName()
            self.image = image
        case let .titleUpdated(title):
            appendLinkingAuthor(peer.isChannel ? L.chat.serviceChannelUpdatedTitle(title) : L.chat.serviceGroupUpdatedTitle1(authorName, title), color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .customText(text, _, additionalAttributes):
            
            if text.contains("post_suggest") {
                
                var peer: Peer = peer
                if let monoforumId = (peer as? TelegramChannel)?.linkedMonoforumId {
                    peer = message.peers[monoforumId] ?? peer
                }
                self.suggestPostHeader = SuggestpostHeader(text: text, peer: peer, authorName: authorName, isIncoming: isIncoming)
            } else {
                let _ = attributedString.append(string: text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
                if let additionalAttributes = additionalAttributes {
                    for (range, key, value) in additionalAttributes.attributes {
                        attributedString.addAttribute(key, value: value, range: range)
                    }
                }
            }
        case .pinnedMessageUpdated:
            var replyMessageText = ""
            var pinnedId: MessageId?
            for attribute in message.attributes {
                if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                    let text = (pullText(from: message).string as String).replacingOccurrences(of: "\n", with: " ")
                    replyMessageText = message.restrictedText(context.contentSettings) ?? text
                    pinnedId = attribute.messageId
                }
            }
            let cutted = replyMessageText.prefixWithDots(30)
            _ = attributedString.append(string: L.chat.serviceGroupUpdatedPinnedMessage1(authorName, cutted), color: grayTextColor, font: NSFont.normal(theme.fontSize))
            let pinnedRange = attributedString.string.nsstring.range(of: cutted)
            if pinnedRange.location != NSNotFound {
                attributedString.add(link: LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                    if let pinnedId = pinnedId {
                        chatInteraction?.focusMessageId(nil, .init(messageId: pinnedId, string: nil), .CenterEmpty)
                    }
                }), for: pinnedRange, color: grayTextColor)
                attributedString.addAttribute(NSAttributedString.Key.font, value: NSFont.medium(theme.fontSize), range: pinnedRange)
            }
            linkAuthorName()
        case .channelMigratedFromGroup, .groupMigratedToChannel:
            let _ =  attributedString.append(string: L.chat.serviceGroupMigratedToSupergroup, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .messageAutoremoveTimeoutUpdated(seconds, autoSourcePeerId):
            
            if let authorId = authorId {
                if authorId == context.peerId {
                    if seconds > 0 {
                        if autoSourcePeerId == context.peerId {
                            let _ =  attributedString.append(string: L.chat.autoremoveTimerSetUserGlobalYou(autoremoveLocalized(Int(seconds))), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                            
                        } else {
                            let _ =  attributedString.append(string: L.chat.serviceSecretChatSetTimerSelf1(autoremoveLocalized(Int(seconds))), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                        }
                        
                    } else {
                        let _ =  attributedString.append(string: L.chat.serviceSecretChatDisabledTimerSelf1, color: grayTextColor, font: NSFont.normal(theme.fontSize))
                    }
                } else {
                    if let peer = coreMessageMainPeer(message) {
                        if peer.isGroup || peer.isSupergroup {
                            if seconds > 0 {
                                let _ =  attributedString.append(string: L.chat.serviceGroupSetTimer(autoremoveLocalized(Int(seconds))), color: grayTextColor, font: .normal(theme.fontSize))
                            } else {
                                let _ =  attributedString.append(string: L.chat.serviceGroupDisabledTimer, color: grayTextColor, font: .normal(theme.fontSize))
                            }
                        } else if peer.isChannel {
                            if seconds > 0 {
                                let _ =  attributedString.append(string: L.chat.serviceChannelSetTimer(autoremoveLocalized(Int(seconds))), color: grayTextColor, font: .normal(theme.fontSize))
                            } else {
                                let _ =  attributedString.append(string: L.chat.serviceChannelDisabledTimer, color: grayTextColor, font: .normal(theme.fontSize))
                            }
                        } else {
                            if seconds > 0 {
                                if autoSourcePeerId == authorId {
                                    let _ =  attributedString.append(string: L.chat.autoremoveTimerSetUserGlobal(authorName, autoremoveLocalized(Int(seconds))), color: grayTextColor, font: .normal(theme.fontSize))
                                } else {
                                    let _ =  attributedString.append(string: L.chat.serviceSecretChatSetTimer1(authorName, autoremoveLocalized(Int(seconds))), color: grayTextColor, font: .normal(theme.fontSize))
                                }
                            } else {
                                let _ =  attributedString.append(string: L.chat.serviceSecretChatDisabledTimer1(authorName), color: grayTextColor, font: .normal(theme.fontSize))
                            }
                        }
                        let range = attributedString.string.nsstring.range(of: authorName)
                        if range.location != NSNotFound {
                            let link = ChatHistoryLink.peerInfo(link: "", peerId:authorId, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                            attributedString.add(link: link, for: range, color: nameColor(authorId))
                            attributedString.addAttribute(NSAttributedString.Key.font, value: NSFont.medium(theme.fontSize), range: range)
                        }
                    }

                }
            }
        case .historyScreenshot:
            appendLinkingAuthor(L.chat.serviceGroupTookScreenshot(authorName), color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .geoProximityReached(fromId, toId, distance):
            let distanceString = stringForDistance(distance: Double(distance))
            let text: String
            if fromId == context.peerId {
                text = L.notification.proximityYouReached1(distanceString, message.peers[toId]?.displayTitle ?? "")
            } else if toId == context.peerId {
                text = L.notification.proximityReachedYou1(message.peers[fromId]?.displayTitle ?? "", distanceString)
            } else {
                text = L.notification.proximityReached1(message.peers[fromId]?.displayTitle ?? "", distanceString, message.peers[toId]?.displayTitle ?? "")
            }
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            if let peer = message.peers[toId], !peer.displayTitle.isEmpty {
                let range = attributedString.string.nsstring.range(of: peer.displayTitle)
                if range.location != NSNotFound {
                    let link = ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                    attributedString.add(link:link, for: range, color: nameColor(peer.id))
                    attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: range)
                    //attributedString.insert(.embeddedAvatar(.init(peer), space: !noSpace, link: link), at: range.location)
                }
            }
            if let peer = message.peers[fromId], !peer.displayTitle.isEmpty {
                let range = attributedString.string.nsstring.range(of: peer.displayTitle)
                if range.location != NSNotFound {
                    let link = ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                    attributedString.add(link: link, for: range, color: nameColor(peer.id))
                    attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: range)
                  //  attributedString.insert(.embeddedAvatar(.init(peer), space: !noSpace, link: link), at: range.location)
                }
            }
        case let .setChatTheme(chatTheme):
            let text: String
            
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
            
            
            switch chatTheme {
            case let .gift(gift, _):
                if let unique = gift.unique {
                    let text: NSAttributedString
                    if isIncoming {
                        text = .initialize(
                            string: L.chat.themeOtherSet(authorName, "\(unique.title + " #" + "\(unique.number)")"),
                            color: grayTextColor,
                            font: .normal(.text)
                        )
                    } else {
                        text = .initialize(
                            string: L.chat.themeSelfSet("\(unique.title + " #" + "\(unique.number)")"),
                            color: grayTextColor,
                            font: .normal(.text)
                        )
                    }

                    self.setThemeData = .init(text: .init(text, alignment: .center), gift: unique)
                }
            case .emoticon:
                let values = MarkdownTemplateValues()
                if message.author?.id == context.peerId {
                    if emoji.isEmpty {
                        text = L.chat.serviceDisabledThemeYou
                    } else {
                        text = L.chat.serviceUpdateThemeYou(values.insert(emoji))
                    }
                } else {
                    if emoji.isEmpty {
                        text = L.chat.serviceDisabledTheme(values.insert(authorName))
                    } else {
                        text = L.chat.serviceUpdateTheme(values.insert(authorName), values.insert(emoji))
                    }
                }
                
                
                let parsed = values.render(text, attributes: MarkdownAttributes.init(body: MarkdownAttributeSet(font: .normal(theme.fontSize), textColor: grayTextColor), bold: MarkdownAttributeSet(font: .medium(theme.fontSize), textColor: grayTextColor), link: MarkdownAttributeSet(font: .medium(theme.fontSize), textColor: linkColor), linkAttribute: { link in
                    return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                        
                    }))
                }))
                attributedString.append(parsed)
                linkAuthorName()
                
                if !emoji.isEmpty {
                    let range = attributedString.string.nsstring.range(of: emoji)
                    if range.location != NSNotFound {
                        attributedString.add(link:LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                            chatInteraction?.setupChatThemes()
                        }), for: range, color: linkColor)
                    }
                }
                
                if let file {
                    attributedString.insertEmbedded(.embeddedAnimated(file), for: clown)
                }
            }
        case let .suggestedProfilePhoto(image):
            
            
            if let image = image {
                                        
                let info = NSMutableAttributedString()
                if authorId == context.peerId {
                    _ = info.append(string: L.chat.serviceSuggestPhotoInfoYou(message.peers[message.id.peerId]?.compactDisplayTitle ?? ""), color: grayTextColor, font: .normal(.text))
                } else {
                    _ = info.append(string: L.chat.serviceSuggestPhotoInfo(authorName), color: grayTextColor, font: .normal(.text))
                }
                self.suggestPhotoData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: TextViewLayout(info, alignment: .center), isIncoming: authorId != context.peerId, image: image)
            } else {
                let text: String
                if authorId == context.peerId {
                    text = L.chat.serviceYouSuggestedPhoto
                } else {
                    text = L.chat.serviceSuggestedPhoto(authorName)
                }
                appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            }
        case let .setChatWallpaper(wallpaper, forBoth):
            
            let text: String
            if authorId == context.peerId {
                if forBoth {
                    let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
                    text = L.chatService.youChangedWallpaperBoth(peerName)
                } else {
                    text = L.chatService.youChangedWallpaper
                }
            } else {
                text = L.chatService.changedWallpaper(authorName)
            }
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            
            let installedWallpaper = entry.additionalData.cachedData?.wallpaper
            self.wallpaperData = .init(wallpaper: wallpaper.uiWallpaper(nil), peerId: message.id.peerId, isIncoming: authorId != context.peerId, forBoth: forBoth, installed: installedWallpaper)
        case .setSameChatWallpaper:
            let text: String
            if authorId == context.peerId {
                text = L.chatService.youChangedToSameWallpaper
            } else {
                text = L.chatService.changedToSameWallpaper(authorName)
            }
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .suggestedBirthday(birthday):
            
            let text: String
            if isIncoming {
                text = L.chat.serviceBirthdaySuggestedToYou(authorName)
            } else if let peer = message.peers[message.id.peerId] {
                text = L.chat.serviceBirthdaySuggestedToOther(peer.compactDisplayTitle)
            } else {
                text = ""
            }

            self.suggestBirthdayData = .init(text: .init(.initialize(string: text, color: grayTextColor, font: .normal(.text)), alignment: .center), birthday: birthday, isIncoming: isIncoming)
        case let .copyProtectionToggle(_, newValue):
            let name = authorId == context.peerId ? L.chat.serviceYou : authorName
            if newValue {
                let _ = attributedString.append(string: L.chatService.copyProtectionSharingDisabled(name), color: grayTextColor, font: .normal(theme.fontSize))
            } else {
                let _ = attributedString.append(string: L.chatService.copyProtectionSharingEnabled(name), color: grayTextColor, font: .normal(theme.fontSize))
            }
            if let authorId = authorId {
                let range = attributedString.string.nsstring.range(of: name)
                if range.location != NSNotFound {
                    let link = ChatHistoryLink.peerInfo(link: "", peerId:authorId, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                    attributedString.add(link: link, for: range, color: nameColor(authorId))
                    attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: range)
                }
            }
        case let .copyProtectionRequest(hasExpired, _, newValue):

            let expirePeriod = context.appConfiguration.getGeneralValue("no_forwards_request_expire_period", orElse: 86400)
            let isTimedOut = message.timestamp + expirePeriod < context.timestamp

            
            if hasExpired || isTimedOut {
                let _ = attributedString.append(string: L.chatService.copyProtectionRequestExpired, color: grayTextColor, font: .normal(theme.fontSize))
            } else {
                let name = authorId == context.peerId ? L.chat.serviceYou : authorName
                let headerText = newValue ? L.chatService.copyProtectionWouldLikeDisableIncludes(name) : L.chatService.copyProtectionWouldLikeEnableIncludes(name)

                let headerAttr = NSMutableAttributedString()
                let _ = headerAttr.append(string: headerText, color: grayTextColor, font: .normal(.text))
                if authorId != nil {
                    let range = headerAttr.string.nsstring.range(of: name)
                    if range.location != NSNotFound {
                        headerAttr.addAttribute(.font, value: NSFont.medium(.text), range: range)
                    }
                }
                let textLayout = TextViewLayout(headerAttr, alignment: .center)

                let itemStrings = [
                    L.chatService.copyProtectionForwardingMessages,
                    L.chatService.copyProtectionSavingPhotosVideos,
                    L.chatService.copyProtectionCopyingMessages,
                    L.chatService.copyProtectionTakingScreenshots
                ]
                let itemLayouts: [TextViewLayout] = itemStrings.map { text in
                    let attr = NSMutableAttributedString()
                    let _ = attr.append(string: text, color: grayTextColor, font: .normal(.text))
                    return TextViewLayout(attr, alignment: .left)
                }


                let isOutgoing = authorId == context.peerId
                let isActive = !isTimedOut && !isOutgoing

                self.copyProtectionRequestData = .init(text: textLayout, items: itemLayouts, isActive: isActive, theme: theme, context: context, accept: {
                    _ = (context.engine.peers.toggleMessageCopyProtection(peerId: message.id.peerId, enabled: newValue, requestMessageId: message.id) |> deliverOnMainQueue).start(next: { result in
                        switch result {
                        case .applied:
                            showModalText(for: context.window, text: newValue ? L.chatService.copyProtectionSharingDisabledToast : L.chatService.copyProtectionSharingEnabledToast)
                        case .requested:
                            showModalText(for: context.window, text: newValue ? L.chatService.copyProtectionSharingWillBeDisabled : L.chatService.copyProtectionSharingWillBeEnabled)
                        }
                    })
                }, reject: {
                    _ = (context.engine.peers.toggleMessageCopyProtection(peerId: message.id.peerId, enabled: !newValue, requestMessageId: message.id) |> deliverOnMainQueue).start(next: { result in
                        switch result {
                        case .applied:
                            showModalText(for: context.window, text: !newValue ? L.chatService.copyProtectionSharingDisabledToast : L.chatService.copyProtectionSharingEnabledToast)
                        case .requested:
                            showModalText(for: context.window, text: !newValue ? L.chatService.copyProtectionSharingWillBeDisabled : L.chatService.copyProtectionSharingWillBeEnabled)
                        }
                    })
                })
            }
        default:
            break
        }
    }
}
