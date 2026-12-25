import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public enum PeerMuteRules {
    public enum State: Equatable {
        case followDefault
        case on
        case mutedUntil(Int32)
        public static let forever: State = .mutedUntil(Int32.max)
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
        public func isMuted(_ peer: Peer?) -> Bool {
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

    public static func isMuted(_ settings: PeerNotificationSettings?, peer: Peer, global: PostboxGlobalNotificationSettings, serverNow: Int32) -> Bool {
        isMuted(settings, byDefault: !global.defaultIncludePeer(peer), serverNow: serverNow)
    }

    public static func isMuted(topic: State, chatMuted: Bool, serverNow: Int32) -> Bool {
        isMuted(topic, inherited: chatMuted, serverNow: serverNow)
    }

    public static func isMuted(topic: PeerMuteState?, chat: PeerMuteState?, byDefault: Bool, serverNow: Int32) -> Bool {
        isMuted(topic: state(topic), chatMuted: isMuted(chat, byDefault: byDefault, serverNow: serverNow), serverNow: serverNow)
    }

    public static func toggleChange(topic: PeerMuteState?, chat: PeerMuteState?, isTopic: Bool, byDefault: Bool, serverNow: Int32) -> Change? {
        let own = state(isTopic ? topic : chat)
        if case let .mutedUntil(until) = own, until <= serverNow { return .forever }
        if isTopic, own == .followDefault, isMuted(topic: topic, chat: chat, byDefault: byDefault, serverNow: serverNow) { return .unmute }
        return nil
    }

    public static func toggle(_ engine: TelegramEngine, peerId: PeerId, threadId: Int64?) -> Signal<Void, NoError> {
        let difference = engine.account.network.globalTimeDifference
        return engine.account.postbox.transaction { transaction -> Change? in
            let peer = transaction.getPeer(peerId)
            let topic = threadId.flatMap { transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: $0)?.data.get(MessageHistoryThreadData.self)?.notificationSettings.muteState }
            let chat = (transaction.getPeerNotificationSettings(id: peer?.notificationSettingsPeerId ?? peerId) as? TelegramPeerNotificationSettings)?.muteState
            let byDefault = peer.map { !transaction.getGlobalNotificationSettings().defaultIncludePeer($0) } ?? false
            return toggleChange(topic: topic, chat: chat, isTopic: threadId != nil, byDefault: byDefault, serverNow: serverNow(timeDifference: difference))
        } |> mapToSignal { change -> Signal<Void, NoError> in
            guard let change else { return engine.peers.togglePeerMuted(peerId: peerId, threadId: threadId) }
            return engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: change.muteInterval)
        }
    }

    public static func allMuted(_ chats: [Bool]) -> Bool { !chats.contains(false) }

    public static func allMuted(_ postbox: Postbox, peerIds: [PeerId], serverNow: Int32) -> Signal<Bool, NoError> {
        postbox.transaction { transaction -> Bool in
            let global = transaction.getGlobalNotificationSettings()
            return allMuted(peerIds.map { id in
                guard let peer = transaction.getPeer(id) else { return isMuted(transaction.getPeerNotificationSettings(id: id), byDefault: false, serverNow: serverNow) }
                return isMuted(transaction.getPeerNotificationSettings(id: peer.notificationSettingsPeerId ?? id), peer: peer, global: global, serverNow: serverNow)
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
        switch state {
        case .on: return 0
        case .followDefault: return byDefault ? Int(Int32.max) : 0
        case let .mutedUntil(until): return until > serverNow ? Int(until) : 0
        }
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
