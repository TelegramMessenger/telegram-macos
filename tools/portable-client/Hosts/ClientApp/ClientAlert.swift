import Foundation
import PlatformServices
import Postbox
import TelegramCore

let appName = "Telegram"

enum L {
    static var text: (String) -> String = { $0 }

    enum notification {
        static var lockedPreview: String { L.text("Notification.LockedPreview") }
        static var reactionHidden: String { L.text("Notification.Reaction.Hidden") }
    }
}

struct ClientScene {
    var locked = false
    var focused = false
    var chat: PeerAndThreadId?

    func shows(_ message: Message) -> Bool { !locked && focused && chat?.peerId == message.id.peerId && (chat?.threadId == nil || chat?.threadId == message.threadId) }
}

struct ClientAlert {
    static let replyCategory = "reply"

    let message: Message
    private let presentation: NotificationPresentation
    private let topic: MessageHistoryThreadData?
    private let isScheduled: Bool

    init?(_ message: Message, isUnread: Bool, topic: MessageHistoryThreadData?, own: PeerId, global: GlobalNotificationSettingsSet, peer: TelegramPeerNotificationSettings?) {
        (self.message, self.topic) = (message, topic)
        isScheduled = message.flags.contains(.WasScheduled) || message.attributes.contains { $0 is OutgoingScheduleInfoMessageAttribute }
        presentation = messageNotificationPresentation(peer: message.peers[message.id.peerId], globalSettings: global, peerSettings: topic?.notificationSettings.over(peer) ?? peer)
        guard isScheduled ? !presentation.muted : isUnread && message.author?.id != own, message.forwardInfo?.flags.contains(.isImported) != true else { return nil }
    }

    func isWanted(_ settings: InAppNotificationSettings, in scene: ClientScene, now: Int32) -> Bool {
        settings.enabled && settings.muteUntil < now && (!scene.focused || !settings.showNotificationsOutOfFocus && !scene.shows(message))
    }

    func request(_ account: AccountRecordId, own: PeerId, settings: InAppNotificationSettings, scene: ClientScene, labels: ClientLabels) -> PlatformNotificationRequest {
        let peer = message.peers[message.id.peerId], hidden = scene.locked || !settings.displayPreviews || !presentation.showPreview
        let (body, subtitle) = presentation.preview(.message(secret: peer is TelegramSecretChat), displayPreviews: settings.displayPreviews, screenLocked: scene.locked) {
            let author = labels.isGroup(peer) && !isScheduled && message.author?.id != peer?.id ? message.author.map(labels.person) : nil
            let line = [author, topic?.info.title].compactMap { $0 }.joined(separator: " → ")
            return (labels.preview(message.withUpdatedText(concealed)), line.isEmpty ? nil : line)
        }
        let answerable = !hidden && !isScheduled && topic?.locks(peer) != true && peer.map { canSendMessagesToPeer(EnginePeer($0)) } == true
        var facts: [String: Any] = ["accountId": account.int64, "timestamp": message.timestamp]
        setNotificationMessageId(message.id, for: "reply", in: &facts)
        return PlatformNotificationRequest(identifier: NotificationKey.deliveredMessage(message.id, accountId: account), title: hidden ? appName : title(peer, own, labels), subtitle: subtitle, body: body,
                                           soundName: scene.locked || message.muted || settings.tone == .none || presentation.sound == .none ? nil : PlatformNotificationRequest.defaultSoundName,
                                           categoryIdentifier: answerable ? Self.replyCategory : nil, userInfo: facts, hasActionButton: !isScheduled, dismissButtonTitle: hidden || isScheduled ? nil : labels.text("Notification.MarkAsRead"))
    }

    private func title(_ peer: Peer?, _ own: PeerId, _ labels: ClientLabels) -> String {
        if isScheduled, peer?.id == own { return labels.text("Notification.Reminder") }
        let shared = peer is TelegramGroup || peer is TelegramChannel, name = shared ? labels.title(peer) : labels.person(isScheduled ? peer : message.author)
        return (isScheduled ? "📆 " : "") + name + (message.muted ? " 🔕" : "")
    }

    private var concealed: String {
        var text = message.text
        for entity in message.textEntitiesAttribute?.entities ?? [] {
            if case .Spoiler = entity.type { text = text.spoiler(NSRange(entity.range)) }
        }
        return [servicePeerId, verifyCodePeerId].contains(message.id.peerId) ? loginCodeRanges(in: text).reduce(text) { $0.spoiler($1) } : text
    }
}

extension TelegramPeerNotificationSettings {
    func over(_ peer: TelegramPeerNotificationSettings?) -> TelegramPeerNotificationSettings {
        guard let peer else { return self }
        return TelegramPeerNotificationSettings(muteState: muteState == .default ? peer.muteState : muteState, messageSound: messageSound == .default ? peer.messageSound : messageSound,
                                                displayPreviews: displayPreviews == .default ? peer.displayPreviews : displayPreviews, storySettings: peer.storySettings)
    }
}
