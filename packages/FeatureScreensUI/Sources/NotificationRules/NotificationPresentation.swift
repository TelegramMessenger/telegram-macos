import Foundation
import InAppSettings
import Postbox
import TelegramCore

public struct NotificationPresentation {
    let muted: Bool
    public let sound: PeerMessageSound
    let showPreview, hideSender: Bool
    var serverNow: Int32 = PeerMuteRules.serverNow()
    public static let visible = NotificationPresentation(muted: false, sound: .default, showPreview: true, hideSender: false)
    enum Preview {
        case message(secret: Bool)
        case reaction
    }

    @inline(__always)
    func preview(_ kind: Preview, displayPreviews: Bool, screenLocked: Bool,
                 content: () -> (text: String, subtitle: String?)) -> (text: String, subtitle: String?) {
        switch kind {
        case let .message(secret): if !displayPreviews || !showPreview || secret || screenLocked { return (L.notification.lockedPreview, nil) }
        case .reaction: if hideSender || !displayPreviews || screenLocked { return (L.notification.reactionHidden, nil) }
        }
        return content()
    }
    func photo<Photo>(_ photo: @autoclosure () -> Photo?, screenLocked: Bool) -> Photo? { hideSender || screenLocked ? nil : photo() }
    func reactionTitle(_ title: String, screenLocked: Bool) -> String { hideSender || screenLocked ? appName : title }
}

extension NotificationPresentation {
    func isMuted(topic: PeerMuteState?) -> Bool { PeerMuteRules.isMuted(topic: PeerMuteRules.state(topic), chatMuted: muted, serverNow: serverNow) }
}

private func effectiveCategorySound(_ sound: PeerMessageSound) -> PeerMessageSound {
    return sound == defaultCloudPeerNotificationSound ? .default : sound
}

public func reactionNotificationPresentation(settings: PeerReactionNotificationSettings) -> NotificationPresentation {
    return NotificationPresentation(muted: false, sound: effectiveCategorySound(settings.sound), showPreview: true, hideSender: settings.hideSender == .hide)
}

public func messageNotificationPresentation(peer: Peer?, globalSettings: GlobalNotificationSettingsSet, peerSettings: TelegramPeerNotificationSettings?, serverNow: Int32 = PeerMuteRules.serverNow()) -> NotificationPresentation {
    let categorySettings: MessageNotificationSettings
    switch peer {
    case let channel as TelegramChannel:
        if case .broadcast = channel.info { categorySettings = globalSettings.channels } else { categorySettings = globalSettings.groupChats }
    case is TelegramUser, is TelegramSecretChat: categorySettings = globalSettings.privateChats
    default: categorySettings = globalSettings.groupChats
    }
    let sound: PeerMessageSound
    if let peerSound = peerSettings?.messageSound, peerSound != .default { sound = peerSound } else { sound = effectiveCategorySound(categorySettings.sound) }
    let preview = peerSettings?.displayPreviews ?? .default, showPreview = preview == .default ? categorySettings.displayPreviews : preview == .show
    return NotificationPresentation(muted: PeerMuteRules.isMuted(peerSettings, peer: peer, defaults: PeerMuteRules.Defaults(globalSettings), serverNow: serverNow), sound: sound, showPreview: showPreview, hideSender: false, serverNow: serverNow)
}

public func messageNotificationSettings(_ message: Message, topic: TelegramPeerNotificationSettings?, settings: (PeerId) -> TelegramPeerNotificationSettings?) -> TelegramPeerNotificationSettings {
    let chat = settings(message.peers[message.id.peerId]?.notificationSettingsPeerId ?? message.id.peerId) ?? TelegramPeerNotificationSettings(muteState: .default, messageSound: .default, displayPreviews: .default, storySettings: .default)
    let person = message.personal ? message.author : nil
    let closestFirst = [topic, person.map { settings($0.id) } ?? chat].compactMap { $0 }
    return chat.withUpdatedMessageSound(closestFirst.map(\.messageSound).first { $0 != .default } ?? .default)
        .withUpdatedDisplayPreviews(closestFirst.map(\.displayPreviews).first { $0 != .default } ?? .default)
}

public func storyNotificationPresentation(peerSettings: PeerStoryNotificationSettings, globalSettings: PeerStoryNotificationSettings, isTopPeer: Bool) -> (hideSender: Bool, sound: PeerMessageSound)? {
    let mute = peerSettings.mute == .default ? globalSettings.mute : peerSettings.mute
    guard mute == .unmuted || mute == .default && isTopPeer else { return nil }
    let hideSender = peerSettings.hideSender == .default ? globalSettings.hideSender : peerSettings.hideSender
    return (hideSender == .hide, peerSettings.sound != .default ? peerSettings.sound : effectiveCategorySound(globalSettings.sound))
}

func splitMessageNotificationText(_ text: String) -> (text: String, subtitle: String?) {
    let parts = text.components(separatedBy: "\r")
    return parts.count > 1 ? (parts[1], parts[0]) : (text, nil)
}

public struct NotificationHistory {
    private var keys: Set<String> = [], order: [String] = [], oldest = 0
    public init() {}
    public func contains(_ key: String) -> Bool { keys.contains(key) }

    public mutating func record(_ key: String) {
        guard keys.insert(key).inserted else { return }
        if order.count < 1000 { return order.append(key) }
        keys.remove(order[oldest])
        order[oldest] = key
        oldest += 1
        if oldest == order.count { oldest = 0 }
    }
}
