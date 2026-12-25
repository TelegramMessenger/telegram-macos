import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

/// The one answer to "is this chat muted", and the one list of what "mute" and "unmute" write.
///
/// The engine decides whether a message notifies in `resolveNotificationSettings`: the chat's own setting, then the
/// topic's own setting on top of it; `default` changes nothing, `unmuted` notifies, `muted(until)` is silent only while
/// `until` lies ahead. A mute that has run out is therefore NOT muted, and it beats the default of the account settings
/// (the engine writes `unmuted`, not `default`, when it resets it). Every place of the app asks this rule instead of
/// reading `muteState` on its own.
///
/// `until` is a server time, so "now" is the server's now (`serverNow(timeDifference:)`), the same difference the chat
/// list takes off every message date.
public enum PeerMuteRules {
    /// What a chat setting says once the clock and the default are known.
    public enum State: Equatable {
        case followDefault
        case on
        case mutedUntil(Int32)
        public static let forever: State = .mutedUntil(Int32.max)
    }

    /// The default for chats of one kind (the "Private Chats, Groups, Channels" rows of the notification settings).
    public struct Defaults: Equatable {
        public var privateChats, groupChats, channels: Bool
        /// `true` where the account settings mute that kind of chat.
        public init(privateChatsMuted: Bool, groupChatsMuted: Bool, channelsMuted: Bool) {
            (privateChats, groupChats, channels) = (privateChatsMuted, groupChatsMuted, channelsMuted)
        }
        public static let none = Defaults(privateChatsMuted: false, groupChatsMuted: false, channelsMuted: false)
        public init(_ settings: GlobalNotificationSettingsSet) {
            self.init(privateChatsMuted: !settings.privateChats.enabled, groupChatsMuted: !settings.groupChats.enabled, channelsMuted: !settings.channels.enabled)
        }
        public init(_ settings: EngineGlobalNotificationSettings) {
            self.init(privateChatsMuted: !settings.privateChats.enabled, groupChatsMuted: !settings.groupChats.enabled, channelsMuted: !settings.channels.enabled)
        }
        /// Users and secret chats follow the private setting, a broadcast channel the channel one, everything else (and a
        /// peer that is not known) the group one.
        public func isMuted(_ peer: Peer?) -> Bool {
            if peer is TelegramUser || peer is TelegramSecretChat { return privateChats }
            if let channel = peer as? TelegramChannel, case .broadcast = channel.info { return channels }
            return groupChats
        }
    }

    /// The server's now in seconds; `timeDifference` is `server - this computer`, as `context.timeDifference` and
    /// `network.globalTimeDifference` have it.
    public static func serverNow(timeDifference: TimeInterval = 0, localNow: Date = Date()) -> Int32 {
        let seconds = (localNow.timeIntervalSince1970 + timeDifference).rounded(.down)
        return seconds.isFinite ? Int32(clamping: Int64(max(-1e12, min(1e12, seconds)))) : 0
    }

    public static func state(_ state: PeerMuteState?) -> State {
        switch state {
        case .none, .default?: return .followDefault
        case .unmuted?: return .on
        case let .muted(until)?: return .mutedUntil(until)
        }
    }

    public static func state(_ state: EnginePeer.NotificationSettings.MuteState?) -> State {
        switch state {
        case .none, .default?: return .followDefault
        case .unmuted?: return .on
        case let .muted(until)?: return .mutedUntil(until)
        }
    }

    /// One setting: `inherited` is what the setting above it says (the chat's default, or the chat for a topic).
    public static func isMuted(_ state: State, inherited: Bool, serverNow: Int32) -> Bool {
        switch state {
        case .followDefault: return inherited
        case .on: return false
        case let .mutedUntil(until): return until > serverNow
        }
    }

    public static func isMuted(_ state: PeerMuteState?, byDefault: Bool, serverNow: Int32) -> Bool {
        isMuted(self.state(state), inherited: byDefault, serverNow: serverNow)
    }

    public static func isMuted(_ settings: PeerNotificationSettings?, byDefault: Bool, serverNow: Int32) -> Bool {
        isMuted((settings as? TelegramPeerNotificationSettings)?.muteState, byDefault: byDefault, serverNow: serverNow)
    }

    public static func isMuted(_ settings: PeerNotificationSettings?, peer: Peer?, defaults: Defaults, serverNow: Int32) -> Bool {
        isMuted(settings, byDefault: defaults.isMuted(peer), serverNow: serverNow)
    }

    /// The same for a place that holds Postbox's own accessor of the defaults.
    public static func isMuted(_ settings: PeerNotificationSettings?, peer: Peer, global: PostboxGlobalNotificationSettings, serverNow: Int32) -> Bool {
        isMuted(settings, byDefault: !global.defaultIncludePeer(peer), serverNow: serverNow)
    }

    /// A topic: its own setting on top of the chat's answer; a topic left on `default` is as muted as its chat.
    public static func isMuted(topic: State, chatMuted: Bool, serverNow: Int32) -> Bool {
        isMuted(topic, inherited: chatMuted, serverNow: serverNow)
    }

    public static func isMuted(topic: PeerMuteState?, chat: PeerMuteState?, byDefault: Bool, serverNow: Int32) -> Bool {
        isMuted(topic: state(topic), chatMuted: isMuted(chat, byDefault: byDefault, serverNow: serverNow), serverNow: serverNow)
    }

    /// A topic that is shown as muted only because its chat is muted has no setting of its own, so "Unmute" has to write
    /// one (the engine's own toggle would mute it for ever).
    public static func unmuteNeedsOwnSetting(topic: PeerMuteState?) -> Bool { state(topic) == .followDefault }

    /// A folder is muted for a menu ("Unmute All") when every chat in it is muted. A folder without chats counts as muted,
    /// as it did.
    public static func allMuted(_ chats: [Bool]) -> Bool { !chats.contains(false) }

    /// Is every one of these chats muted, as the chat list shows them (their own setting, else the default of their kind).
    /// A chat the database does not know yet has only its own setting to go by.
    public static func allMuted(_ postbox: Postbox, peerIds: [PeerId], serverNow: Int32) -> Signal<Bool, NoError> {
        postbox.transaction { transaction -> Bool in
            let global = transaction.getGlobalNotificationSettings()
            return allMuted(peerIds.map { id in
                guard let peer = transaction.getPeer(id) else { return isMuted(transaction.getPeerNotificationSettings(id: id), byDefault: false, serverNow: serverNow) }
                return isMuted(transaction.getPeerNotificationSettings(id: peer.notificationSettingsPeerId ?? id), peer: peer, global: global, serverNow: serverNow)
            })
        }
    }

    /// The `mutedUntil` of a chat record: 0 when not muted, the time it ends, `Int32.max` for ever; a chat that is muted
    /// by the default of the account settings has no end and reads as for ever.
    public static func mutedUntil(_ state: PeerMuteState?, byDefault: Bool, serverNow: Int32) -> Int {
        mutedUntil(self.state(state), byDefault: byDefault, serverNow: serverNow)
    }

    public static func mutedUntil(_ state: EnginePeer.NotificationSettings.MuteState?, byDefault: Bool, serverNow: Int32) -> Int {
        mutedUntil(self.state(state), byDefault: byDefault, serverNow: serverNow)
    }

    public static func mutedUntil(_ state: State, byDefault: Bool, serverNow: Int32) -> Int {
        switch state {
        case .on: return 0
        case .followDefault: return byDefault ? Int(Int32.max) : 0
        case let .mutedUntil(until): return until > serverNow ? Int(until) : 0
        }
    }

    /// What a person can ask of the mute of a chat. Every place that writes a mute asks for one of these.
    public enum Change: Equatable {
        /// "Unmute": the chat notifies, whatever the account settings say about its kind.
        case unmute
        /// Muted without an end.
        case forever
        /// Muted for this many seconds from now.
        case seconds(Int32)
        /// Back to what the account settings say (a chat that returns from the archive).
        case followDefault

        /// What the engine's `updatePeerMuteSetting(muteInterval:)` takes.
        public var muteInterval: Int32? {
            switch self {
            case .unmute: return 0
            case .forever: return Int32.max
            case let .seconds(seconds): return seconds <= 0 ? 0 : seconds
            case .followDefault: return nil
            }
        }

        /// A number of seconds from a menu or a Loom document: below zero is for ever, zero is unmute.
        public init(seconds: Int) {
            if seconds < 0 { self = .forever } else if seconds == 0 { self = .unmute } else { self = .seconds(Int32(clamping: seconds)) }
        }

        /// What the menu entry of a chat does at this moment: a muted chat is unmuted, one that is not is muted for ever.
        public static func toggle(isMuted: Bool) -> Change { isMuted ? .unmute : .forever }
    }
}
