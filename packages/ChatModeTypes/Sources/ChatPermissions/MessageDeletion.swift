import RepliesPeerIds
import SharedCore
import TelegramCore

public struct MessageDeletion: Equatable {
    public enum Reach: Equatable {
        case onlyMe, offersEveryone, everyone
    }

    public enum Warning: Equatable {
        case suggestedPost(CurrencyAmount.Currency)
        case giveaway(until: Int32)
    }

    public struct Account {
        let peerId: EnginePeer.Id, limits: LimitsConfiguration, timestamp: Int32

        public init(peerId: EnginePeer.Id, limits: LimitsConfiguration, timestamp: Int32) {
            self.peerId = peerId
            self.limits = limits
            self.timestamp = timestamp
        }
    }

    public let reach: Reach
    public let warning: Warning?
    public let members: [EnginePeer.Id]
    public let bansMembers: Bool

    public init(_ messages: [EngineRawMessage], account: Account) {
        let shared = messages.filter { $0.id.namespace != Namespaces.Message.EphemeralLocal }
        let reaches = shared.map { Self.reach(of: $0, account: account) }
        reach = reaches.isEmpty || reaches.contains(.onlyMe) ? .onlyMe : reaches.contains(.everyone) ? .everyone : .offersEveryone
        warning = messages.lazy.compactMap { Self.suggestedPost($0, account: account) }.first
            ?? messages.lazy.compactMap { Self.giveaway($0, account: account) }.first
        let authors = shared.map { Self.member(of: $0, account: account) }
        members = authors.contains(nil) ? [] : authors.reduce(into: []) { found, author in
            if let author, !found.contains(author) { found.append(author) }
        }
        bansMembers = shared.allSatisfy { ($0.peers[$0.id.peerId] as? TelegramChannel)?.hasPermission(.banMembers) == true }
    }

    public func type(everyone: Bool) -> InteractiveMessagesDeletionType {
        switch reach {
        case .onlyMe: return .forLocalPeer
        case .offersEveryone: return everyone ? .forEveryone : .forLocalPeer
        case .everyone: return .forEveryone
        }
    }

    private static func reach(of message: EngineRawMessage, account: Account) -> Reach {
        if message.id.peerId == account.peerId || Namespaces.Message.allScheduled.contains(message.id.namespace) { return .onlyMe }
        let own = !message.effectivelyIncoming(account.peerId)
        switch message.peers[message.id.peerId] {
        case is TelegramChannel, is TelegramSecretChat:
            return .everyone
        case let user as TelegramUser:
            if user.botInfo != nil || user.id == RepliesPeerIds.current { return .onlyMe }
            if message.media.contains(where: { $0 is TelegramMediaDice }), isYounger(message, than: .secondsInDay, account: account) { return .onlyMe }
            if account.limits.canRemoveIncomingMessagesInPrivateChats { return .offersEveryone }
            return own && isYounger(message, than: account.limits.maxMessageRevokeIntervalInPrivateChats, account: account) ? .offersEveryone : .onlyMe
        case let group as TelegramGroup:
            guard case .member = group.role else { return .offersEveryone }
            return own && isYounger(message, than: account.limits.maxMessageRevokeInterval, account: account) ? .offersEveryone : .onlyMe
        default:
            return .onlyMe
        }
    }

    private static func isYounger(_ message: EngineRawMessage, than interval: Int32, account: Account) -> Bool {
        Int(message.timestamp) + Int(interval) > Int(account.timestamp)
    }

    private static func suggestedPost(_ message: EngineRawMessage, account: Account) -> Warning? {
        guard isYounger(message, than: .secondsInDay, account: account) else { return nil }
        return message.attributes.lazy.compactMap { $0 as? PublishedSuggestedPostMessageAttribute }.first.map { .suggestedPost($0.currency) }
    }

    private static func giveaway(_ message: EngineRawMessage, account: Account) -> Warning? {
        guard let giveaway = message.media.lazy.compactMap({ $0 as? TelegramMediaGiveaway }).first, giveaway.untilDate > account.timestamp else { return nil }
        return .giveaway(until: giveaway.untilDate)
    }

    private static func member(of message: EngineRawMessage, account: Account) -> EnginePeer.Id? {
        guard let channel = message.peers[message.id.peerId] as? TelegramChannel, case .group = channel.info, channel.hasPermission(.deleteAllMessages),
              message.flags.contains(.Incoming), let author = message.effectiveAuthor?.id, author != account.peerId, author != channel.id else { return nil }
        return author
    }
}

public func canDelete(_ message: EngineRawMessage, accountPeerId: EnginePeer.Id) -> Bool {
    if message.id.namespace == Namespaces.Message.EphemeralLocal { return true }
    switch message.id.peerId.namespace {
    case Namespaces.Peer.CloudChannel:
        let channel = message.peers[message.id.peerId] as? TelegramChannel
        if channel?.hasPermission(.deleteAllMessages) == true { return true }
        if let channel, case .broadcast = channel.info { return canManageOwnChannelPost(message.flags, isService: message.media.first is TelegramMediaAction, channel: channel) }
        return !message.effectivelyIncoming(accountPeerId)
    case Namespaces.Peer.CloudUser, Namespaces.Peer.SecretChat:
        return !isScreenshotNote(message)
    default:
        return true
    }
}

private func isScreenshotNote(_ message: EngineRawMessage) -> Bool {
    message.media.contains {
        guard case .historyScreenshot? = ($0 as? TelegramMediaAction)?.action else { return false }
        return true
    }
}
