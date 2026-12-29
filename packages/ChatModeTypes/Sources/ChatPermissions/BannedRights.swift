import TelegramCore

private let banSendMediaSubFlags: TelegramChatBannedRightsFlags = [
    .banSendPhotos,
    .banSendVideos,
    .banSendGifs,
    .banSendMusic,
    .banSendFiles,
    .banSendVoice,
    .banSendInstantVideos,
    .banEmbedLinks,
    .banSendPolls,
    .banSendReactions,
]

public struct ChatBoosts {
    public let required: Int32, applied: Int32

    public init?(_ cachedData: EngineCachedPeerData?) {
        let data = cachedData as? CachedChannelData
        self.init(required: data?.boostsToUnrestrict, applied: data?.appliedBoosts)
    }

    public init?(required: Int32?, applied: Int32?) {
        guard let required, required > 0 else { return nil }
        (self.required, self.applied) = (required, applied ?? 0)
    }

    public var isEnough: Bool { applied >= required }
    public var missing: Int32 { isEnough ? 0 : required - applied }
}

public func canBypassChatRestrictions(_ cachedData: EngineCachedPeerData?) -> Bool {
    return ChatBoosts(cachedData)?.isEnough == true
}

public func bannedPermission(from peer: EnginePeer?, for flags: TelegramChatBannedRightsFlags, cachedData: EngineCachedPeerData? = nil) -> (until: Int32, personal: Bool)? {
    guard let peer else { return nil }
    let ignoreDefault = canBypassChatRestrictions(cachedData)
    func restriction(_ flags: TelegramChatBannedRightsFlags) -> (Int32, Bool)? {
        switch peer {
        case let .channel(channel):
            return channel.hasBannedPermission(flags, ignoreDefault: ignoreDefault)
        case let .legacyGroup(group):
            return group.hasBannedPermission(flags) ? (Int32.max, false) : nil
        default:
            return nil
        }
    }
    if let banned = restriction(flags) { return banned }
    guard flags.rawValue.nonzeroBitCount == 1, banSendMediaSubFlags.contains(flags) else { return nil }
    return restriction(.banSendMedia)
}
