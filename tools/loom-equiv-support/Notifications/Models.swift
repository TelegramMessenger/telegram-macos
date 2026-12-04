import Foundation
import LoomCore

enum PeerMessageSound: Equatable {
    case none, `default`, bundledModern(id: Int32), bundledClassic(id: Int32), cloud(fileId: Int64)
}

enum PeerMuteState {
    case `default`, unmuted, muted(until: Int32)
}

enum PeerNotificationDisplayPreviews {
    case `default`, show, hide
}

struct PeerStoryNotificationSettings {
    enum Mute { case `default`, unmuted, muted }
    enum HideSender { case `default`, show, hide }
    var mute: Mute = .default
    var hideSender: HideSender = .default
    var sound: PeerMessageSound = .default
}

struct TelegramPeerNotificationSettings {
    static let defaultSettings = Self(muteState: .unmuted)
    var muteState: PeerMuteState = .default
    var messageSound: PeerMessageSound = .default
    var displayPreviews: PeerNotificationDisplayPreviews = .default
    var storySettings = PeerStoryNotificationSettings()
}

struct MessageNotificationSettings {
    var enabled = true
    var displayPreviews = true
    var sound: PeerMessageSound = .default
    var storySettings = PeerStoryNotificationSettings()
}

struct GlobalNotificationSettingsSet {
    var privateChats = MessageNotificationSettings()
    var groupChats = MessageNotificationSettings()
    var channels = MessageNotificationSettings()
}

struct PeerId {
    let value: Int64
    func toInt64() -> Int64 { value }
}

struct EnginePeer {
    let id: PeerId
    let displayTitle: String
    func _asPeer() -> Self { self }
}

struct NotificationException {
    var peer: EnginePeer
    var settings: TelegramPeerNotificationSettings
}

struct NotificationSoundList {
    struct NotificationSound {
        struct File {
            struct Id { let id: Int64 }
            let fileId: Id
            let fileName: String?
            let isVoice: Bool
        }
        let file: File

        init(_ id: Int64, _ name: String?, voice: Bool = false) {
            file = File(fileId: .init(id: id), fileName: name, isVoice: voice)
        }
    }
    let sounds: [NotificationSound]
}

struct FixtureDate {
    static let now: Int32 = 1_800_000_000
    let timeIntervalSince1970 = Double(now)
}

func stringForMediumDate(timestamp: Int32) -> String {
    "Formatted date \(timestamp)"
}

extension String {
    var nsstring: NSString { self as NSString }
}
