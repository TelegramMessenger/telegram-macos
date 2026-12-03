import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import Localization
import MessageTextUtils
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func callText(_ action: TelegramMediaActionType) {
        let message = self.message
        let peer = self.peer
        let chatInteraction = self.chatInteraction
        let context = self.context
        let theme = self.theme
        let linkColor = self.linkColor
        let grayTextColor = self.grayTextColor
        let authorId = self.authorId
        let authorName = self.authorName
        let nameColor = self.nameColor
        let attributedString = self.attributedString
        switch action {
        case let .phoneCall(callId: _, discardReason: reason, duration: duration, _):
            if let reason = reason {
                switch reason {
                case .busy:
                    _ = attributedString.append(string: L.chatList.serviceCallCancelled, color: grayTextColor, font: NSFont.normal(theme.fontSize))
                case .disconnect:
                    _ = attributedString.append(string: L.chatList.serviceCallMissed, color: grayTextColor, font: NSFont.normal(theme.fontSize))
                case .hangup:
                    if let duration = duration {
                        if message.author?.id == context.peerId {
                            _ = attributedString.append(string: L.chatList.serviceCallOutgoing(.durationTransformed(elapsed: Int(duration))), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                        } else {
                            _ = attributedString.append(string: L.chatList.serviceCallIncoming(.durationTransformed(elapsed: Int(duration))), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                        }
                    }
                case .missed:
                    _ = attributedString.append(string: L.chatList.serviceCallMissed, color: grayTextColor, font: NSFont.normal(theme.fontSize))
                }
            } else if let duration = duration {
                if authorId == context.peerId {
                    _ = attributedString.append(string: L.chatList.serviceCallOutgoing(.durationTransformed(elapsed: Int(duration))), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                } else {
                    _ = attributedString.append(string: L.chatList.serviceCallIncoming(.durationTransformed(elapsed: Int(duration))), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                }
            }
        case let .groupPhoneCall(callId, accessHash, scheduleDate, duration):
            let text: String
            if let duration = duration {
                if peer.isChannel {
                    text = L.chat.serviceVoiceChatFinishedChannel1(autoremoveLocalized(Int(duration)))
                } else if authorId == context.peerId {
                    text = L.chat.serviceVoiceChatFinishedYou(autoremoveLocalized(Int(duration)))
                } else {
                    text = L.chat.serviceVoiceChatFinished(authorName, autoremoveLocalized(Int(duration)))
                }
                let _ = attributedString.append(string: text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            } else {
                let markdownValues = MarkdownTemplateValues()
                if peer.isChannel {
                    if let scheduled = scheduleDate {
                        text = L.chat.serviceVoiceChatScheduledChannel1(stringForMediumDate(timestamp: scheduled))
                    } else {
                        text = L.chat.serviceVoiceChatStartedChannel1
                    }
                } else if authorId == context.peerId {
                    if let scheduled = scheduleDate {
                        text = L.chat.serviceVoiceChatScheduledYou(stringForMediumDate(timestamp: scheduled))
                    } else {
                        text = L.chat.serviceVoiceChatStartedYou
                    }
                } else {
                    if let scheduled = scheduleDate {
                        text = L.chat.serviceVoiceChatScheduled(markdownValues.insert(authorName), stringForMediumDate(timestamp: scheduled))
                    } else {
                        text = L.chat.serviceVoiceChatStarted(markdownValues.insert(authorName))
                    }
                }
                let parsed = markdownValues.render(text, attributes: MarkdownAttributes.init(body: MarkdownAttributeSet(font: .normal(theme.fontSize), textColor: grayTextColor), bold: MarkdownAttributeSet(font: .medium(theme.fontSize), textColor: grayTextColor), link: MarkdownAttributeSet(font: .medium(theme.fontSize), textColor: linkColor), linkAttribute: { [weak chatInteraction] link in
                    return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                        
                        let call = chatInteraction?.presentation.groupCall?.activeCall ?? CachedChannelData.ActiveCall(id: callId, accessHash: accessHash, title: nil, scheduleTimestamp: scheduleDate, subscribedToScheduled: false, isStream: false)
                        
                        chatInteraction?.joinGroupCall(call, nil)
                    }))
                }))
                attributedString.append(parsed)
            }
            
            linkAuthorName()
        case let .inviteToGroupPhoneCall(callId, accessHash, peerIds):
            let text: String
            let values = MarkdownTemplateValues()
            
            let list = NSMutableAttributedString()
            for peerId in peerIds {
                
                if let peer = message.peers[peerId] {
                    let range = list.append(string: peer.displayTitle, color: nameColor(peerId), font: .medium(theme.fontSize))
                    let link = ChatHistoryLink.peerInfo(link: "", peerId:peerId, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                    list.add(link: link, for: range, color: nameColor(peer.id))
                    if peerId != peerIds.last {
                        _ = list.append(string: ", ", color: grayTextColor, font: .normal(theme.fontSize))
                    }
                    if range.location != NSNotFound {
                  //      list.insert(.embeddedAvatar(.init(peer), space: !noSpace, link: link), at: range.location)
                        if peerId == peerIds.last {
                            list.insert(.initialize(string: " "), at: range.location)
                        }
                    }
                }
            }
            
            if message.author?.id == context.peerId {
                text = L.chat.serviceVoiceChatInvitationByYou("%mark%")
            } else if peerIds.first == context.peerId {
                text = L.chat.serviceVoiceChatInvitationForYou(values.insert(authorName))
            } else {
                text = L.chat.serviceVoiceChatInvitation(values.insert(authorName), "%mark%")
            }
            
            let parsed = values.render(text, attributes: MarkdownAttributes.init(body: MarkdownAttributeSet(font: .normal(theme.fontSize), textColor: grayTextColor), bold: MarkdownAttributeSet(font: .medium(theme.fontSize), textColor: grayTextColor), link: MarkdownAttributeSet(font: .medium(theme.fontSize), textColor: linkColor), linkAttribute: { [weak chatInteraction] link in
                return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                    chatInteraction?.joinGroupCall(CachedChannelData.ActiveCall(id: callId, accessHash: accessHash, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: false), nil)
                }))
            }))
            attributedString.append(parsed)
            
            let markRange = attributedString.string.nsstring.range(of: "%mark%")
            if markRange.location != NSNotFound {
                attributedString.replaceCharacters(in: markRange, with: list)
            }
            linkAuthorName()
        default:
            break
        }
    }
}
