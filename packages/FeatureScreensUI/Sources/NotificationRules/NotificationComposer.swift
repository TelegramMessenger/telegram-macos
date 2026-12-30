import Foundation
import PlatformServices
import TelegramCore

let appName = "Telegram"

public func shouldPresentNotification(primary: Bool, isKeyWindow: @autoclosure () -> Bool?, showNotificationsOutOfFocus: Bool, wasScheduled: Bool) -> Bool {
    if !primary { return true }
    guard let isKeyWindow = isKeyWindow() else { return false }
    return !showNotificationsOutOfFocus || !isKeyWindow || wasScheduled
}

public func hiddenChatNotification(_ notification: PlatformNotificationRequest, allowsActivity: Bool, hidden: Bool) -> PlatformNotificationRequest? {
    guard allowsActivity else { return nil }
    guard hidden else { return notification }
    var notification = notification
    notification.title = appName
    notification.subtitle = nil
    notification.body = L.notification.lockedPreview
    (notification.image, notification.categoryIdentifier) = (nil, nil)
    return notification
}

public struct NotificationComposer {
    let accountId: AccountRecordId, accountPeer: EnginePeer, repliesPeerId: EnginePeer.Id
    let severalAccounts, displayPreviews, screenLocked: Bool
    let deviceTone: PeerMessageSound, soundPaths: [(PeerMessageSound, String?)]
    let displayTitle: (EnginePeer) -> String

    public init(accountId: AccountRecordId, accountPeer: EnginePeer, repliesPeerId: EnginePeer.Id, severalAccounts: Bool, displayPreviews: Bool, screenLocked: Bool,
                deviceTone: PeerMessageSound, soundPaths: [(PeerMessageSound, String?)], displayTitle: @escaping (EnginePeer) -> String) {
        (self.accountId, self.accountPeer, self.repliesPeerId) = (accountId, accountPeer, repliesPeerId)
        (self.severalAccounts, self.displayPreviews, self.screenLocked) = (severalAccounts, displayPreviews, screenLocked)
        (self.deviceTone, self.soundPaths, self.displayTitle) = (deviceTone, soundPaths, displayTitle)
    }

    public func message(_ message: EngineMessage, of source: NotificationSource, presentation: NotificationPresentation, image: @autoclosure () -> PlatformImage?,
                        canSendMessage: (_ peer: EnginePeer, _ isThread: Bool) -> Bool, text: () -> String, reaction: () -> String,
                        repliesChatTitle: () -> String?) -> PlatformNotificationRequest {
        let scheduled = source.isScheduledDelivery(message), reference = message._asMessage().sourceReference
        let peer = message.peers[message.id.peerId].map(EnginePeer.init), inReplies = message.id.peerId == repliesPeerId
        var title: String, soundName = soundName(presentation.sound), kind = NotificationPresentation.Preview.reaction, isGroup = false, secret = false
        switch peer {
        case .legacyGroup?: isGroup = true
        case let .channel(channel)?: if case .group = channel.info { isGroup = true }
        case .secretChat?: secret = true
        default: break
        }
        switch source {
        case .reaction: title = presentation.reactionTitle(peer.map(displayTitle) ?? "", screenLocked: screenLocked)
        case .messages:
            kind = .message(secret: secret)
            title = screenLocked ? appName : (isGroup ? peer : message.author).map(displayTitle) ?? ""
            if scheduled { title = message.id.peerId == accountPeer.id ? L.notification.reminder : "📆 \(title)" }
            if message._asMessage().muted {
                soundName = nil
                title += " 🔕"
            }
        }
        let (body, subtitle) = presentation.preview(kind, displayPreviews: displayPreviews, screenLocked: screenLocked) {
            var body: String, subtitle: String?
            switch source {
            case let .reaction(_, peer, _, _, _, _):
                body = message.id.peerId.namespace == Namespaces.Peer.CloudUser
                    ? L.notification.contactReacted(reaction(), text()) : L.notification.groupReacted(displayTitle(peer), reaction(), text())
            case .messages: (body, subtitle) = splitMessageNotificationText(text())
            }
            if scheduled { subtitle = nil }
            if inReplies { subtitle = repliesChatTitle() }
            if let threadData = source.threadData, let title = subtitle { subtitle = "\(title) → \(threadData.info.title)" }
            return (body, subtitle)
        }
        var canReply = !scheduled && !screenLocked
        if canReply, let peer {
            if isGroup { canReply = canSendMessage(peer, false) } else if inReplies {
                if let sourcePeerId = reference?.messageId.peerId, let sourcePeer = message.peers[sourcePeerId] { canReply = canSendMessage(EnginePeer(sourcePeer), true) }
            } else if case .channel = peer { canReply = false }
        }
        return PlatformNotificationRequest(identifier: NotificationKey.deliveredMessage(message.id, accountId: accountId), title: withAccount(title), subtitle: subtitle, body: body,
                                           soundName: soundName, categoryIdentifier: canReply ? "reply" : nil, userInfo: userInfo(message, of: source, reference: reference?.messageId),
                                           image: presentation.photo(image(), screenLocked: screenLocked), hasActionButton: !scheduled, dismissButtonTitle: secret ? nil : L.notification.markAsRead)
    }

    public func story(_ story: StoryNotification, image: @autoclosure () -> PlatformImage?) -> PlatformNotificationRequest {
        let peer = story.peer, hidden = story.hideSender || screenLocked
        return PlatformNotificationRequest(identifier: NotificationKey.deliveredStory(peer.id, accountId: accountId), title: withAccount(hidden ? appName : displayTitle(peer)),
                                           body: hidden ? L.notification.storyHidden : L.notification.storyPosted, soundName: soundName(story.sound),
                                           userInfo: ["story.peer.id": peer.id.id._internalGetInt64Value(), "story.peer.namespace": peer.id.namespace._internalGetInt32Value(),
                                                      "accountId": accountId.int64, "timestamp": Int32(Date().timeIntervalSince1970)],
                                           image: hidden ? nil : image(), hasActionButton: false)
    }

    private func soundName(_ sound: PeerMessageSound) -> String? {
        guard #available(macOS 10.14, *), deviceTone != .none, !screenLocked else { return nil }
        return soundPaths.first { $0.0 == sound }?.1
    }

    private func withAccount(_ title: String) -> String {
        guard severalAccounts, !screenLocked else { return title }
        return "\(title) → \(accountPeer.addressName ?? displayTitle(accountPeer))"
    }

    private func userInfo(_ message: EngineMessage, of source: NotificationSource, reference: EngineMessage.Id?) -> [String: Any] {
        var info: [String: Any] = ["accountId": accountId.int64, "timestamp": Int32(Date().timeIntervalSince1970)]
        if let reference, message.id.peerId == repliesPeerId { setNotificationMessageId(reference, for: "source", in: &info) }
        if reference != nil || source.threadData != nil { info["is_thread"] = true }
        info["threadId"] = message.threadId
        let root = (message.attributes.first { $0 is ReplyMessageAttribute } as? ReplyMessageAttribute)?.threadMessageId
        let general = message.threadId == 1 ? EngineMessage.Id(peerId: message.id.peerId, namespace: message.id.namespace, id: 1) : nil
        if let thread = root ?? general { setNotificationMessageId(thread, for: "thread", in: &info) }
        if let threadData = source.threadData, let data = EngineCodableEntry(threadData)?.data { info["thread_data"] = data }
        if source.isUnseenReaction { info["reaction"] = UUID().uuidString }
        setNotificationMessageId(message.id, for: "reply", in: &info)
        return info
    }
}
