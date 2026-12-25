import ChatPermissions
import Postbox
import TelegramCore

package enum ChatWritingPanel: Equatable {
    package enum Refusal {
        case nothingAllowed, topicClosed, generalTopicClosed, onlyAnswers, commentsBlocked, secretChatWaiting
    }

    case field, unblock, premiumOnly, returnToGroup, delete
    case notifications(hasInfo: Bool)
    case join(byRequest: Bool)
    case channel(isMember: Bool)
    case boost(Int32)
    case refused(Refusal)
}

package struct ChatWritingAccess {
    package enum Place {
        case chat, topic, comments, other
    }

    package var place: Place
    package var cachedData: CachedPeerData?
    package var isBlocked = false
    package var needsPremium = false
    package var topic: MessageHistoryThreadData?
    package var isGeneralTopicClosed = false
    package var replyId: MessageId?
    package var replyMessage: Message?

    package init(place: Place) {
        self.place = place
    }

    package func panel(for peer: Peer?) -> ChatWritingPanel {
        switch peer {
        case let channel as TelegramChannel:
            return panel(for: channel)
        case let group as TelegramGroup:
            switch group.membership {
            case .Left: return .returnToGroup
            case .Removed: return .delete
            case .Member: return group.hasPermission(.sendSomething) ? .field : .refused(.nothingAllowed)
            }
        case let chat as TelegramSecretChat:
            switch chat.embeddedState {
            case .terminated: return .delete
            case .handshake: return .refused(.secretChatWaiting)
            case .active: return isBlocked ? .unblock : .field
            }
        case _ where needsPremium:
            return .premiumOnly
        case let user as TelegramUser where !user.canSendMessage():
            return .notifications(hasInfo: false)
        default:
            return isBlocked ? .unblock : .field
        }
    }

    private func panel(for channel: TelegramChannel) -> ChatWritingPanel {
        let status = channel.participationStatus, join = ChatWritingPanel.join(byRequest: channel.flags.contains(.requestToJoin))
        if channel.flags.contains(.isGigagroup), status != .member || channel.adminRights == nil && !channel.flags.contains(.isCreator) {
            return status == .left ? join : status == .kicked ? .delete : .notifications(hasInfo: true)
        }
        if place == .chat {
            if let refusal = refusalOutsideTopics(of: channel) { return .refused(refusal) }
        } else if status == .member, place != .other, let topic, !channel.canWrite(in: topic) {
            return .refused(.topicClosed)
        }
        if place == .comments {
            if status == .left, channel.flags.contains(.joinToSend) { return join }
            return status == .kicked ? .refused(.commentsBlocked) : refusal(in: channel) ?? .field
        }
        if status != .member, channel.flags.contains(.isMonoforum) { return .field }
        guard case .broadcast = channel.info else {
            return status == .left ? join : status == .kicked ? .delete : refusal(in: channel) ?? .field
        }
        if status == .kicked { return .delete }
        return status == .member && channel.hasPermission(.sendText) ? .field : .channel(isMember: status == .member)
    }

    private func refusalOutsideTopics(of channel: TelegramChannel) -> ChatWritingPanel.Refusal? {
        guard channel.flags.contains(.isForum) else {
            return channel.flags.contains(.isMonoforum) && replyMessage == nil && channel.hasPermission(.manageDirect) ? .onlyAnswers : nil
        }
        guard channel.participationStatus == .member, !channel.hasPermission(.manageTopics) else { return nil }
        if replyId?.peerId == channel.id { return replyMessage?.associatedThreadInfo?.isClosed == true ? .topicClosed : nil }
        return isGeneralTopicClosed ? .generalTopicClosed : nil
    }

    private func refusal(in channel: TelegramChannel) -> ChatWritingPanel? {
        guard case .group = channel.info else { return nil }
        let boosts = ChatBoosts(cachedData)
        if channel.canSendSomething(ignoreDefault: boosts?.isEnough == true) { return nil }
        if let boosts, !boosts.isEnough, channel.canSendSomething(ignoreDefault: true) { return .boost(boosts.required) }
        return .refused(.nothingAllowed)
    }
}
