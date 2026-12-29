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
    let showPreview: Bool
    switch peerSettings?.displayPreviews ?? .default {
    case .show: showPreview = true
    case .hide: showPreview = false
    case .default: showPreview = categorySettings.displayPreviews
    }
    return NotificationPresentation(muted: PeerMuteRules.isMuted(peerSettings, peer: peer, defaults: PeerMuteRules.Defaults(globalSettings), serverNow: serverNow), sound: sound, showPreview: showPreview, hideSender: false, serverNow: serverNow)
}

public func messageNotificationSettings(_ message: Message, topic: TelegramPeerNotificationSettings?, settings: (EnginePeer.Id) -> TelegramPeerNotificationSettings?) -> TelegramPeerNotificationSettings {
    let chat = settings(message.peers[message.id.peerId]?.notificationSettingsPeerId ?? message.id.peerId) ?? TelegramPeerNotificationSettings(muteState: .default, messageSound: .default, displayPreviews: .default, storySettings: .default)
    let person = message.personal ? message.author : nil
    let closestFirst = [topic, person.map { settings($0.id) } ?? chat].compactMap { $0 }
    return chat.withUpdatedMessageSound(closestFirst.map(\.messageSound).first { $0 != .default } ?? .default)
        .withUpdatedDisplayPreviews(closestFirst.map(\.displayPreviews).first { $0 != .default } ?? .default)
}

public struct StoryNotificationPresentation { public let hideSender: Bool, sound: PeerMessageSound }

public func storyNotificationPresentation(peerSettings: PeerStoryNotificationSettings, globalSettings: PeerStoryNotificationSettings, isTopPeer: Bool) -> StoryNotificationPresentation? {
    let enabled: Bool
    switch peerSettings.mute {
    case .muted: enabled = false
    case .unmuted: enabled = true
    case .default:
        switch globalSettings.mute {
        case .muted: enabled = false
        case .unmuted: enabled = true
        case .default: enabled = isTopPeer
        }
    }
    guard enabled else { return nil }
    let hideSender: Bool
    switch peerSettings.hideSender {
    case .hide: hideSender = true
    case .show: hideSender = false
    case .default: hideSender = globalSettings.hideSender == .hide
    }
    let sound = peerSettings.sound != .default ? peerSettings.sound : effectiveCategorySound(globalSettings.sound)
    return StoryNotificationPresentation(hideSender: hideSender, sound: sound)
}

func splitMessageNotificationText(_ text: String) -> (text: String, subtitle: String?) {
    let bytes = text.utf8
    func separator(from start: String.Index) -> String.Index? {
        var cursor = start
        while let index = bytes[cursor...].firstIndex(of: UInt8(ascii: "\r")) {
            cursor = bytes.index(after: index)
            if cursor == bytes.endIndex || bytes[cursor] != UInt8(ascii: "\n") { return index }
        }
        return nil
    }
    guard let first = separator(from: bytes.startIndex) else { return (text, nil) }
    let body = bytes.index(after: first)
    let end = separator(from: body) ?? bytes.endIndex
    return (String(text[body..<end]), String(text[..<first]))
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
