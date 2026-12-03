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
    func callText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        switch action {
        case let .phoneCall(callId: _, discardReason: reason, duration: duration, isVideo):
            
            if let duration = duration, duration > 0 {
                if message.author?.id == accountPeerId {
                    text = isVideo ? L.chatList.serviceVideoCallOutgoing(.stringForShortCallDurationSeconds(for: duration)) : L.chatList.serviceCallOutgoing(.stringForShortCallDurationSeconds(for: duration))
                } else {
                    text = isVideo ? L.chatList.serviceVideoCallIncoming(.stringForShortCallDurationSeconds(for: duration)) : L.chatList.serviceCallIncoming(.stringForShortCallDurationSeconds(for: duration))
                }
            } else {
                if let reason = reason {
                    let outgoing = !message.flags.contains(.Incoming)
                    
                    switch reason {
                    case .busy:
                        text = outgoing ? (isVideo ? L.chatList.serviceVideoCallCancelled : L.chatList.serviceCallCancelled) : (isVideo ? L.chatList.serviceVideoCallMissed : L.chatList.serviceCallMissed)
                    case .disconnect:
                        text = isVideo ? L.chatList.serviceVideoCallMissed : L.chatList.serviceCallMissed
                    case .hangup:
                        text = outgoing ? (isVideo ? L.chatList.serviceVideoCallCancelled : L.chatList.serviceCallCancelled) : (isVideo ? L.chatList.serviceVideoCallMissed : L.chatList.serviceCallMissed)
                    case .missed:
                        text = outgoing ? (isVideo ? L.chatList.serviceVideoCallCancelled : L.chatList.serviceCallCancelled) : (isVideo ? L.chatList.serviceVideoCallMissed : L.chatList.serviceCallMissed)
                    }
                }
            }
        case let .groupPhoneCall(_, _, scheduledDate, duration):
            if let duration = duration {
                if peer.isChannel {
                    text = L.chat.serviceVoiceChatFinishedChannel1(autoremoveLocalized(Int(duration)))
                } else if authorId == accountPeerId {
                    text = L.chat.serviceVoiceChatFinishedYou(autoremoveLocalized(Int(duration)))
                } else {
                    text = L.chat.serviceVoiceChatFinished(authorName, autoremoveLocalized(Int(duration)))
                }
            } else {
                if peer.isChannel {
                    if let scheduledDate = scheduledDate {
                        text = L.chatList.serviceVoiceChatScheduledChannel1(stringForMediumDate(timestamp: scheduledDate))
                    } else {
                        text = L.chatList.serviceVoiceChatStartedChannel1
                    }
                } else if authorId == accountPeerId {
                    if let scheduledDate = scheduledDate {
                        text = L.chatList.serviceVoiceChatScheduledYou(stringForMediumDate(timestamp: scheduledDate))
                    } else {
                        text = L.chatList.serviceVoiceChatStartedYou
                    }
                } else {
                    if let scheduledDate = scheduledDate {
                        text = L.chatList.serviceVoiceChatScheduled(authorName, stringForMediumDate(timestamp: scheduledDate))
                    } else {
                        text = L.chatList.serviceVoiceChatStarted(authorName)
                    }
                }
            }
        case  let .inviteToGroupPhoneCall(_, _, peerIds):
            
            var list = ""
            for peerId in peerIds {
                if let peer = message.peers[peerId] {
                    list += peer.displayTitle
                    if peerId != peerIds.last {
                        list += ", "
                    }
                }
            }
            
            if authorId == accountPeerId {
                text = L.chatList.serviceVoiceChatInvitationByYou(list)
            } else if peerIds.first == accountPeerId {
                text = L.chatList.serviceVoiceChatInvitationForYou(authorName)
            } else {
                text = L.chatList.serviceVoiceChatInvitation(authorName, list)
            }
        case .conferenceCall(_):
            if authorId == accountPeerId {
                text = L.notification.groupCallOutgoing
            } else {
                text = L.notification.groupCallIncoming
            }
        default:
            break
        }
        return (text, [])
    }
}
