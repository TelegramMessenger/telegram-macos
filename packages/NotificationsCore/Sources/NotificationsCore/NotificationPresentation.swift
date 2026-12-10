import Foundation
import Postbox
import TelegramCore
import TelegramUtils

struct NotificationPresentation {
    let muted: Bool
    let sound: PeerMessageSound
    let showPreview: Bool
    let hideSender: Bool
}

private func effectiveCategorySound(_ sound: PeerMessageSound) -> PeerMessageSound {
    if sound == defaultCloudPeerNotificationSound {
        return .default
    }
    return sound
}

func reactionNotificationPresentation(settings: PeerReactionNotificationSettings) -> NotificationPresentation {
    return NotificationPresentation(muted: false, sound: effectiveCategorySound(settings.sound), showPreview: true, hideSender: settings.hideSender == .hide)
}

func messageNotificationPresentation(peer: Peer?, globalSettings: GlobalNotificationSettingsSet, peerSettings: TelegramPeerNotificationSettings?) -> NotificationPresentation {
    let categorySettings: MessageNotificationSettings
    switch peer {
    case let channel as TelegramChannel:
        if case .broadcast = channel.info {
            categorySettings = globalSettings.channels
        } else {
            categorySettings = globalSettings.groupChats
        }
    case is TelegramUser, is TelegramSecretChat:
        categorySettings = globalSettings.privateChats
    default:
        categorySettings = globalSettings.groupChats
    }
    let sound: PeerMessageSound
    if let peerSound = peerSettings?.messageSound, peerSound != .default {
        sound = peerSound
    } else {
        sound = effectiveCategorySound(categorySettings.sound)
    }
    let showPreview: Bool
    switch peerSettings?.displayPreviews ?? .default {
    case .show:
        showPreview = true
    case .hide:
        showPreview = false
    case .default:
        showPreview = categorySettings.displayPreviews
    }
    return NotificationPresentation(muted: peerSettings?.isMuted ?? false, sound: sound, showPreview: showPreview, hideSender: false)
}

struct StoryNotificationPresentation {
    let hideSender: Bool
    let sound: PeerMessageSound
}

func storyNotificationPresentation(peerSettings: PeerStoryNotificationSettings, globalSettings: PeerStoryNotificationSettings, isTopPeer: Bool) -> StoryNotificationPresentation? {
    let enabled: Bool
    switch peerSettings.mute {
    case .muted:
        enabled = false
    case .unmuted:
        enabled = true
    case .default:
        switch globalSettings.mute {
        case .muted:
            enabled = false
        case .unmuted:
            enabled = true
        case .default:
            enabled = isTopPeer
        }
    }
    guard enabled else {
        return nil
    }
    let hideSender: Bool
    switch peerSettings.hideSender {
    case .hide:
        hideSender = true
    case .show:
        hideSender = false
    case .default:
        hideSender = globalSettings.hideSender == .hide
    }
    let sound = peerSettings.sound != .default ? peerSettings.sound : effectiveCategorySound(globalSettings.sound)
    return StoryNotificationPresentation(hideSender: hideSender, sound: sound)
}

func splitMessageNotificationText(_ text: String) -> (text: String, subtitle: String?) {
    if text.contains("\r") {
        let parts = text.components(separatedBy: "\r")
        return (parts[1], parts[0])
    }
    return (text, nil)
}

struct NotificationHistory {
    private var keys: Set<String> = []
    private var order: [String] = []

    func contains(_ key: String) -> Bool {
        return keys.contains(key)
    }

    mutating func record(_ key: String) {
        if keys.insert(key).inserted {
            order.append(key)
            if order.count > 1000 {
                keys.remove(order.removeFirst())
            }
        }
    }
}
