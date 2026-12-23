import Foundation
import Postbox
import TelegramCore

extension ClientSample {
    private static func id(_ space: PeerId.Namespace, _ number: Int64) -> PeerId { PeerId(namespace: space, id: PeerId.Id._internalFromInt64Value(number)) }

    static let exceptions: NotificationExceptionsList = {
        func made(_ mute: PeerMuteState, sound: PeerMessageSound = .default, previews: PeerNotificationDisplayPreviews = .default, stories: PeerStoryNotificationSettings = .default) -> TelegramPeerNotificationSettings {
            TelegramPeerNotificationSettings(muteState: mute, messageSound: sound, displayPreviews: previews, storySettings: stories)
        }
        return NotificationExceptionsList(peers: [:], settings: [
            id(Namespaces.Peer.CloudUser, 3): made(.muted(until: .max)), id(Namespaces.Peer.CloudUser, 4): made(.unmuted, sound: .bundledModern(id: 4), previews: .hide),
            id(Namespaces.Peer.CloudUser, 5): made(.default, stories: PeerStoryNotificationSettings(mute: .muted, hideSender: .default, sound: .default)),
            id(Namespaces.Peer.CloudGroup, 7): made(.muted(until: Int32(Date().timeIntervalSince1970) + 28_800)), id(Namespaces.Peer.CloudChannel, 8): made(.unmuted, sound: .none),
        ])
    }()
}
