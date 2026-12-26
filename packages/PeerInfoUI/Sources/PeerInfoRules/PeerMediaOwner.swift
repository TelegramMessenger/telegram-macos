public struct PeerMediaQueryPlan: Equatable {
    public let needsGifts: Bool, needsMembers: Bool, needsCommonGroups: Bool, needsStories: Bool, needsSimilarChannels: Bool, needsSimilarBots: Bool
    public let needsSavedMessages: Bool, needsSaved: Bool, needsPolls: Bool, needsTaggedHistory: Bool
}

public struct PeerMediaOwner {
    public enum Kind { case user, group, channel, secretChat, other }

    private let kind: Kind, isOwn: Bool, isBot: Bool, isThread: Bool, isProfile: Bool

    public init(_ kind: Kind, isOwn: Bool, isBot: Bool, isThread: Bool, isProfile: Bool) {
        (self.kind, self.isOwn, self.isBot, self.isThread, self.isProfile) = (kind, isOwn, isBot, isThread, isProfile)
    }

    public var hasProfileGifts: Bool { !isBot && (kind == .user || kind == .channel) }
    public var hasArchive: Bool { isProfile && isOwn && !isThread }
    public var hasMediaDirectory: Bool { isProfile && !isOwn && !isThread && [.user, .group, .channel].contains(kind) }

    public func hasRealBar(isDirectory: Bool) -> Bool { !isProfile && (isOwn || !isDirectory) }

    public func queryPlan(hasLoom: Bool = true, hasCommonGroupsPage: Bool = true, opensWithoutHistory: Bool = false) -> PeerMediaQueryPlan {
        let hasPages = !isProfile || hasLoom
        return PeerMediaQueryPlan(
            needsGifts: isProfile ? hasProfileGifts : kind == .user || kind == .channel,
            needsMembers: hasPages && !isThread && kind != .user && kind != .secretChat,
            needsCommonGroups: (!isProfile || hasCommonGroupsPage) && !isThread && !opensWithoutHistory && kind == .user && !isOwn,
            needsStories: !isThread && (kind == .user || kind == .channel),
            needsSimilarChannels: hasPages && !isThread && kind == .channel,
            needsSimilarBots: hasPages && !isThread && kind == .user && isBot,
            needsSavedMessages: !isThread && isOwn && !isProfile && !opensWithoutHistory,
            needsSaved: hasPages && !isOwn && !isThread && !opensWithoutHistory,
            needsPolls: !isOwn && !opensWithoutHistory,
            needsTaggedHistory: !(isProfile && isOwn) && !opensWithoutHistory
        )
    }
}
