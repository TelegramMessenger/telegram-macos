import TelegramCore
import LocalizedDateFormatting
import RepliesPeerIds

let sendingRightsFlags: TelegramChatBannedRightsFlags = [
    .banSendText,
    .banSendInstantVideos,
    .banSendVoice,
    .banSendPhotos,
    .banSendVideos,
    .banSendStickers,
    .banSendGifs,
    .banSendPolls,
    .banSendFiles,
    .banSendInline,
    .banSendMusic
]

public extension TelegramChannel {
    func canSendSomething(ignoreDefault: Bool = false) -> Bool {
        if case .broadcast = self.info {
            return hasPermission(.sendSomething)
        }
        if self.flags.contains(.isCreator) || self.adminRights != nil {
            return true
        }
        let defaultFlags: TelegramChatBannedRightsFlags = ignoreDefault ? [] : self.defaultBannedRights?.flags ?? []
        let flags = defaultFlags.union(self.bannedRights?.flags ?? [])
        return flags.intersection(sendingRightsFlags) != sendingRightsFlags
    }

    func canWrite(in topic: EngineMessageHistoryThreadData) -> Bool {
        return !topic.isClosed || topic.isOwnedByMe || hasPermission(.manageTopics)
    }
}

public func sendingRights(for media: EngineMedia?) -> [TelegramChatBannedRightsFlags] {
    switch media {
    case nil, .webpage, .contact, .geo, .invoice, .giveaway, .giveawayResults:
        return [.banSendText]
    case .poll, .todo:
        return [.banSendPolls]
    case .image:
        return [.banSendPhotos]
    case .story, .paidContent:
        return [.banSendPhotos, .banSendVideos]
    case .dice:
        return [.banSendStickers]
    case .game:
        return [.banSendGames]
    case let .file(file):
        return [sendingRight(for: file)]
    default:
        return []
    }
}

private func sendingRight(for file: TelegramMediaFile) -> TelegramChatBannedRightsFlags {
    if file.isSticker || file.isAnimatedSticker || file.isVideoSticker { return .banSendStickers }
    if file.isAnimated && file.isVideo { return .banSendGifs }
    if file.isMusic { return .banSendMusic }
    if file.isVoice { return .banSendVoice }
    if file.isInstantVideo { return .banSendInstantVideos }
    return file.isVideo ? .banSendVideos : .banSendFiles
}

private func sendingRights(for message: EngineRawMessage) -> [TelegramChatBannedRightsFlags] {
    return (message.attributes.contains { $0 is InlineBotMessageAttribute } ? [.banSendInline] : []) + sendingRights(for: message.media.first.map(EngineMedia.init))
}

public func checkForwardPermission(_ message: EngineRawMessage, for peer: EngineRawPeer?, cachedData: EngineCachedPeerData? = nil) -> String? {
    return permissionText(from: peer, forAll: sendingRights(for: message), cachedData: cachedData)
}

public func permissionText(from peer: EngineRawPeer?, forAll rights: [TelegramChatBannedRightsFlags], cachedData: EngineCachedPeerData? = nil) -> String? {
    return rights.lazy.compactMap { permissionText(from: peer, for: $0, cachedData: cachedData) }.first
}

public func permissionText(from peer: EngineRawPeer?, for flags: TelegramChatBannedRightsFlags, cachedData: EngineCachedPeerData? = nil) -> String? {
    guard let (untilDate, personal) = bannedPermission(from: peer?.restrictionPeer, for: flags, cachedData: cachedData) else { return nil }
    func text(_ until: (String) -> String, _ forever: @autoclosure () -> String, _ standard: @autoclosure () -> String) -> String {
        guard personal else { return standard() }
        guard untilDate != 0, untilDate != Int32.max else { return forever() }
        return until(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
    }
    switch flags {
    case .banSendText:
        return text(L.channel.persmissionDeniedSendMessagesUntil, L.channel.persmissionDeniedSendMessagesForever, L.channel.persmissionDeniedSendMessagesDefaultRestrictedText)
    case .banSendStickers:
        return text(L.channel.persmissionDeniedSendStickersUntil, L.channel.persmissionDeniedSendStickersForever, L.channel.persmissionDeniedSendStickersDefaultRestrictedText)
    case .banSendGifs:
        return text(L.channel.persmissionDeniedSendGifsUntil, L.channel.persmissionDeniedSendGifsForever, L.channel.persmissionDeniedSendGifsDefaultRestrictedText)
    case .banSendMedia:
        return text(L.channel.persmissionDeniedSendMediaUntil, L.channel.persmissionDeniedSendMediaForever, L.channel.persmissionDeniedSendMediaDefaultRestrictedText)
    case .banSendPolls:
        return text(L.channel.persmissionDeniedSendPollUntil, L.channel.persmissionDeniedSendPollForever, L.channel.persmissionDeniedSendPollDefaultRestrictedText)
    case .banSendInline, .banSendGames:
        return text(L.channel.persmissionDeniedSendInlineUntil, L.channel.persmissionDeniedSendInlineForever, L.channel.persmissionDeniedSendInlineDefaultRestrictedText)
    case .banSendVoice:
        return text(L.channel.persmissionDeniedSendVoiceUntil, L.channel.persmissionDeniedSendVoiceForever, L.channel.persmissionDeniedSendVoiceDefaultRestrictedText)
    case .banSendInstantVideos:
        return text(L.channel.persmissionDeniedSendInstantVideoUntil, L.channel.persmissionDeniedSendInstantVideoForever, L.channel.persmissionDeniedSendInstantVideoDefaultRestrictedText)
    case .banSendVideos:
        return text(L.channel.persmissionDeniedSendVideoUntil, L.channel.persmissionDeniedSendVideoForever, L.channel.persmissionDeniedSendVideoDefaultRestrictedText)
    case .banSendPhotos:
        return text(L.channel.persmissionDeniedSendPhotoUntil, L.channel.persmissionDeniedSendPhotoForever, L.channel.persmissionDeniedSendPhotoDefaultRestrictedText)
    case .banSendFiles:
        return text(L.channel.persmissionDeniedSendFileUntil, L.channel.persmissionDeniedSendFileForever, L.channel.persmissionDeniedSendFileDefaultRestrictedText)
    case .banSendMusic:
        return text(L.channel.persmissionDeniedSendMusicUntil, L.channel.persmissionDeniedSendMusicForever, L.channel.persmissionDeniedSendMusicDefaultRestrictedText)
    default:
        return nil
    }
}

public extension EngineRawPeer {
    var restrictionPeer: EnginePeer? {
        if let channel = self as? TelegramChannel { return .channel(channel) }
        return (self as? TelegramGroup).map(EnginePeer.legacyGroup)
    }

    func canSendMessage(_ isThreadMode: Bool = false, media: EngineRawMedia? = nil, threadData: EngineMessageHistoryThreadData? = nil, cachedData: EngineCachedPeerData? = nil) -> Bool {
        return canSend(sendingRights(for: media.map(EngineMedia.init)), isThreadMode: isThreadMode, threadData: threadData, cachedData: cachedData)
    }

    func canSendAnyMessage(threadData: EngineMessageHistoryThreadData? = nil) -> Bool {
        return canSend([], threadData: threadData)
    }

    func accepts(_ message: EngineRawMessage, isThreadMode: Bool = false, threadData: EngineMessageHistoryThreadData? = nil) -> Bool {
        if let channel = self as? TelegramChannel {
            let media = message.media.first, isMonoforum = channel.flags.contains(.isMonoforum)
            if case .broadcast = channel.info, media is TelegramMediaTodo { return false }
            if isMonoforum, media is TelegramMediaTodo || media is TelegramMediaPoll { return false }
        }
        return canSend(sendingRights(for: message), isThreadMode: isThreadMode, threadData: threadData)
    }

    func canSend(_ rights: [TelegramChatBannedRightsFlags], isThreadMode: Bool = false, threadData: EngineMessageHistoryThreadData? = nil, cachedData: EngineCachedPeerData? = nil) -> Bool {
        guard self.id != RepliesPeerIds.current, self.id != RepliesPeerIds.verificationCodes else { return false }
        let target = restrictionPeer
        let isAllowed = rights.allSatisfy { bannedPermission(from: target, for: $0, cachedData: cachedData) == nil }
        if case let .channel(channel)? = target {
            if case .broadcast = channel.info {
                return channel.hasPermission(.sendSomething) && isAllowed
            }
            if let threadData, !channel.canWrite(in: threadData) { return false }
            let status = channel.participationStatus
            return (status == .member || status == .left && isThreadMode) && isAllowed && channel.canSendSomething(ignoreDefault: canBypassChatRestrictions(cachedData))
        } else if case let .legacyGroup(group)? = target {
            return group.membership == .Member && group.hasPermission(.sendSomething) && isAllowed
        } else if let secret = self as? TelegramSecretChat {
            return secret.embeddedState == .active
        }
        return true
    }

    func textSendingRights(cachedData: EngineCachedPeerData?, isPremiumRequired: Bool) -> TextSendingRights {
        let ignoreDefault = canBypassChatRestrictions(cachedData)
        if let channel = self as? TelegramChannel, case .group = channel.info, channel.participationStatus == .member {
            if channel.flags.contains(.isGigagroup), channel.adminRights == nil, !channel.flags.contains(.isCreator) {
                return TextSendingRights(canSend: false, reason: L.chat.gigagroupHelp)
            }
            if !channel.hasPermission(.sendText, ignoreDefault: ignoreDefault) {
                return TextSendingRights(canSend: false, reason: permissionText(from: channel, for: .banSendText, cachedData: cachedData)
                    ?? L.channel.persmissionDeniedSendMessagesDefaultRestrictedText)
            }
        } else if let group = self as? TelegramGroup, group.membership == .Member, group.hasBannedPermission(.banSendText) {
            return TextSendingRights(canSend: false, reason: permissionText(from: group, for: .banSendText)
                ?? L.channel.persmissionDeniedSendMessagesDefaultRestrictedText)
        }
        let isBlocked = (cachedData as? CachedUserData)?.isBlocked ?? false
        guard !isBlocked, !isPremiumRequired, canSendMessagesToPeer(EnginePeer(self), ignoreDefault: ignoreDefault),
              canSendMessage(false, cachedData: cachedData) else {
            return TextSendingRights(canSend: false, reason: nil)
        }
        return TextSendingRights(canSend: true, reason: nil)
    }
}

public struct TextSendingRights: Equatable {
    public let canSend: Bool
    public let reason: String?

    public init(canSend: Bool, reason: String?) {
        self.canSend = canSend
        self.reason = reason
    }
}
