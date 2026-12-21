import TelegramCore
import TelegramTheme
import TelegramUtils

extension ServiceTextContext {
    func callText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        switch action {
        case let .phoneCall(callId: _, discardReason: reason, duration: duration, isVideo):
            if let duration, duration > 0 {
                text = phoneCallDurationServiceText(.stringForShortCallDurationSeconds(for: duration), isVideo: isVideo,
                                                    outgoing: message.author?.id == accountPeerId)
            } else if let reason {
                let cancelled: Bool
                switch reason {
                case .disconnect: cancelled = false
                case .busy, .hangup, .missed: cancelled = !message.flags.contains(.Incoming)
                }
                if isVideo {
                    text = cancelled ? L.chatList.serviceVideoCallCancelled : L.chatList.serviceVideoCallMissed
                } else {
                    text = cancelled ? L.chatList.serviceCallCancelled : L.chatList.serviceCallMissed
                }
            }
        case let .groupPhoneCall(_, _, scheduledDate, duration):
            text = groupCallServiceText(duration: duration, scheduledDate: scheduledDate, authorName: authorName,
                                        isChannel: peer.isChannel, authoredByAccount: authorId == accountPeerId, preview: true)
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

func phoneCallDurationServiceText(_ duration: String, isVideo: Bool, outgoing: Bool) -> String {
    if isVideo {
        return outgoing ? L.chatList.serviceVideoCallOutgoing(duration) : L.chatList.serviceVideoCallIncoming(duration)
    }
    return outgoing ? L.chatList.serviceCallOutgoing(duration) : L.chatList.serviceCallIncoming(duration)
}

func groupCallServiceText(duration: Int32?, scheduledDate: Int32?, authorName: String, isChannel: Bool,
                                 authoredByAccount: Bool, preview: Bool, insert: (String) -> String = { $0 }) -> String {
    if let duration {
        let elapsed = autoremoveLocalized(Int(duration))
        if isChannel { return L.chat.serviceVoiceChatFinishedChannel1(elapsed) }
        if authoredByAccount { return L.chat.serviceVoiceChatFinishedYou(elapsed) }
        return L.chat.serviceVoiceChatFinished(authorName, elapsed)
    }
    let date = scheduledDate.map { stringForMediumDate(timestamp: $0) }
    if isChannel {
        if let date { return preview ? L.chatList.serviceVoiceChatScheduledChannel1(date) : L.chat.serviceVoiceChatScheduledChannel1(date) }
        return preview ? L.chatList.serviceVoiceChatStartedChannel1 : L.chat.serviceVoiceChatStartedChannel1
    }
    if authoredByAccount {
        if let date { return preview ? L.chatList.serviceVoiceChatScheduledYou(date) : L.chat.serviceVoiceChatScheduledYou(date) }
        return preview ? L.chatList.serviceVoiceChatStartedYou : L.chat.serviceVoiceChatStartedYou
    }
    let author = insert(authorName)
    if let date { return preview ? L.chatList.serviceVoiceChatScheduled(author, date) : L.chat.serviceVoiceChatScheduled(author, date) }
    return preview ? L.chatList.serviceVoiceChatStarted(author) : L.chat.serviceVoiceChatStarted(author)
}
