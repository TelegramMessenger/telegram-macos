import Foundation
import SwiftSignalKit
import TelegramCore

public enum PeerMuteRules {
    public enum State: Equatable {
        case followDefault
        case on
        case mutedUntil(Int32)
    }

    public struct Defaults: Equatable {
        public var privateChats, groupChats, channels: Bool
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
        public func isMuted(_ peer: EngineRawPeer?) -> Bool {
            if peer is TelegramUser || peer is TelegramSecretChat { return privateChats }
            if let channel = peer as? TelegramChannel, case .broadcast = channel.info { return channels }
            return groupChats
        }
    }

    public static func serverNow(timeDifference: TimeInterval = 0, localNow: Date = Date()) -> Int32 {
        let seconds = (localNow.timeIntervalSince1970 + timeDifference).rounded(.down)
        return seconds.isFinite ? Int32(clamping: Int64(max(-1e12, min(1e12, seconds)))) : 0
    }

    public static func state(_ state: PeerMuteState?) -> State {
        self.state(state.map { EnginePeer.NotificationSettings.MuteState($0) })
    }

    public static func state(_ state: EnginePeer.NotificationSettings.MuteState?) -> State {
        switch state {
        case .none, .default?: return .followDefault
        case .unmuted?: return .on
        case let .muted(until)?: return .mutedUntil(until)
        }
    }

    public static func isMuted(_ state: State, inherited: Bool, serverNow: Int32) -> Bool {
        activeMute(state, inherited: inherited, serverNow: serverNow) != nil
    }

    private static func activeMute(_ state: State, inherited: Bool, serverNow: Int32) -> Int32? {
        switch state {
        case .followDefault: return inherited ? .max : nil
        case .on: return nil
        case let .mutedUntil(until): return until > serverNow ? until : nil
        }
    }

    public static func isMuted(_ state: PeerMuteState?, byDefault: Bool, serverNow: Int32) -> Bool {
        isMuted(self.state(state), inherited: byDefault, serverNow: serverNow)
    }

    public static func isMuted(_ settings: TelegramPeerNotificationSettings?, byDefault: Bool, serverNow: Int32) -> Bool {
        isMuted(settings?.muteState, byDefault: byDefault, serverNow: serverNow)
    }

    public static func isMuted(_ settings: TelegramPeerNotificationSettings?, peer: EngineRawPeer?, defaults: Defaults, serverNow: Int32) -> Bool {
        isMuted(settings, byDefault: defaults.isMuted(peer), serverNow: serverNow)
    }

    public static func isMuted(topic: PeerMuteState?, chat: PeerMuteState?, byDefault: Bool, serverNow: Int32) -> Bool {
        isMuted(state(topic), inherited: isMuted(chat, byDefault: byDefault, serverNow: serverNow), serverNow: serverNow)
    }

    public static func toggleChange(topic: PeerMuteState?, chat: PeerMuteState?, isTopic: Bool, byDefault: Bool, serverNow: Int32) -> Change? {
        let own = state(isTopic ? topic : chat)
        if case let .mutedUntil(until) = own, until <= serverNow { return .forever }
        if isTopic, own == .followDefault, isMuted(topic: topic, chat: chat, byDefault: byDefault, serverNow: serverNow) { return .unmute }
        return nil
    }

    public static func toggle(_ engine: TelegramEngine, peerId: EnginePeer.Id, threadId: Int64?, shownMuted: Bool? = nil) -> Signal<Void, NoError> {
        let difference = engine.account.network.globalTimeDifference
        return engine.withStoredData { data -> (muted: Bool, change: Change?) in
            let peer = data.peer(peerId)
            let topic = threadId.flatMap { data.threadInfo(peerId: peerId, threadId: $0)?.data.get(MessageHistoryThreadData.self)?.notificationSettings.muteState }
            let chat = (data.notificationSettings(peer?.notificationSettingsPeerId ?? peerId) as? TelegramPeerNotificationSettings)?.muteState
            let byDefault = peer.map { !data.globalNotificationSettings().defaultIncludePeer($0) } ?? false
            let now = serverNow(timeDifference: difference)
            return (isMuted(topic: topic, chat: chat, byDefault: byDefault, serverNow: now), toggleChange(topic: topic, chat: chat, isTopic: threadId != nil, byDefault: byDefault, serverNow: now))
        } |> mapToSignal { muted, change -> Signal<Void, NoError> in
            if let shownMuted, muted != shownMuted { return .single(Void()) }
            guard let change = shownMuted.map(Change.toggle(isMuted:)) ?? change else { return engine.peers.togglePeerMuted(peerId: peerId, threadId: threadId) }
            return engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: change.muteInterval)
        }
    }

    public static func allMuted(_ chats: [Bool]) -> Bool { !chats.contains(false) }

    public static func allMuted(_ engine: TelegramEngine, peerIds: [EnginePeer.Id], serverNow: Int32) -> Signal<Bool, NoError> {
        engine.withStoredData { data -> Bool in
            let global = data.globalNotificationSettings()
            return allMuted(peerIds.map { id in
                let peer = data.peer(id), settings = data.notificationSettings(peer?.notificationSettingsPeerId ?? id) as? TelegramPeerNotificationSettings
                return isMuted(settings, byDefault: peer.map { !global.defaultIncludePeer($0) } ?? false, serverNow: serverNow)
            })
        }
    }

    public static func mutedUntil(_ state: PeerMuteState?, byDefault: Bool, serverNow: Int32) -> Int {
        mutedUntil(self.state(state), byDefault: byDefault, serverNow: serverNow)
    }

    public static func mutedUntil(_ state: EnginePeer.NotificationSettings.MuteState?, byDefault: Bool, serverNow: Int32) -> Int {
        mutedUntil(self.state(state), byDefault: byDefault, serverNow: serverNow)
    }

    public static func mutedUntil(_ state: State, byDefault: Bool, serverNow: Int32) -> Int {
        Int(activeMute(state, inherited: byDefault, serverNow: serverNow) ?? 0)
    }

    public enum Change: Equatable {
        case unmute
        case forever
        case seconds(Int32)
        case followDefault

        public var muteInterval: Int32? {
            switch self {
            case .unmute: return 0
            case .forever: return Int32.max
            case let .seconds(seconds): return seconds <= 0 ? 0 : seconds
            case .followDefault: return nil
            }
        }

        public init(seconds: Int) {
            if seconds < 0 { self = .forever } else if seconds == 0 { self = .unmute } else { self = .seconds(Int32(clamping: seconds)) }
        }

        public static func toggle(isMuted: Bool) -> Change { isMuted ? .unmute : .forever }

        public static func until(_ date: Date, now: Date = Date()) -> Change {
            let seconds = date.timeIntervalSince(now)
            guard seconds.isFinite else { return .unmute }
            let whole = Int64(max(0, min(seconds, 4e9)))
            return whole > 0 ? .seconds(Int32(clamping: whole)) : .unmute
        }
    }
}
