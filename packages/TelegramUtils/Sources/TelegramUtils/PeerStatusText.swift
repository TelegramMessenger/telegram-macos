import Foundation
import ColorPalette
import Strings
import TelegramContext
import TelegramCore
import TelegramTheme
import PlatformServices

public struct PeerStatusStringTheme {
    public let titleColor: PlatformColor
    public let statusColor: PlatformColor
    public let highlightColor: PlatformColor
    public let highlightIfActivity: Bool

    public init(titleColor: PlatformColor = theme.colors.text, statusColor: PlatformColor = theme.colors.grayText, highlightColor: PlatformColor = theme.colors.accent, highlightIfActivity: Bool = true) {
        self.titleColor = titleColor
        self.statusColor = statusColor
        self.highlightColor = highlightColor
        self.highlightIfActivity = highlightIfActivity
    }

    public init(_ colors: ColorPalette, highlightIfActivity: Bool = true) {
        self.init(titleColor: colors.text, statusColor: colors.grayText, highlightColor: colors.accent, highlightIfActivity: highlightIfActivity)
    }
}

public struct PeerStatusStringResult: ValueEquatable {
    public let title: String
    public let status: String
    public let titleColor: PlatformColor
    public let statusColor: PlatformColor
    public let presence: TelegramUserPresence?

    public init(title: String, status: String, theme: PeerStatusStringTheme, statusColor: PlatformColor? = nil, presence: TelegramUserPresence? = nil) {
        self.title = title
        self.status = status
        self.titleColor = theme.titleColor
        self.statusColor = statusColor ?? theme.statusColor
        self.presence = presence
    }

    private init(_ source: PeerStatusStringResult, title: String, status: String) {
        self.title = title
        self.status = status
        self.titleColor = source.titleColor
        self.statusColor = source.statusColor
        self.presence = source.presence
    }

    public func withUpdatedTitle(_ string: String) -> PeerStatusStringResult {
        PeerStatusStringResult(self, title: string, status: status)
    }

    public func withUpdatedStatus(_ string: String) -> PeerStatusStringResult {
        PeerStatusStringResult(self, title: title, status: string)
    }

    public func isValueEqual(to rhs: PeerStatusStringResult) -> Bool {
        title == rhs.title && status == rhs.status && titleColor == rhs.titleColor
            && statusColor == rhs.statusColor && presence == rhs.presence
    }
}

public func stringStatus(for peerView: EngineRawPeerView, context: any AccountContextProtocol, theme: PeerStatusStringTheme = PeerStatusStringTheme(), onlineMemberCount: Int32? = nil, memberCount preciseMemberCount: Int32? = nil, expanded: Bool = false, ignoreActivity: Bool = false) -> PeerStatusStringResult {
    stringStatus(for: peerView, timeDifference: { context.timeDifference }, theme: theme, onlineMemberCount: onlineMemberCount, memberCount: preciseMemberCount, expanded: expanded, ignoreActivity: ignoreActivity)
}

func stringStatus(for peerView: EngineRawPeerView, timeDifference: () -> TimeInterval, theme: PeerStatusStringTheme, onlineMemberCount: Int32? = nil, memberCount preciseMemberCount: Int32? = nil, expanded: Bool = false, ignoreActivity: Bool = false) -> PeerStatusStringResult {
    let mainPeer = peerViewMainPeer(peerView)
    let peer = (mainPeer as? TelegramChannel)?.isMonoForum == true ? peerViewMonoforumMainPeer(peerView) : mainPeer
    return peerStatusLine(peer: peer, presence: peer.flatMap { peerView.peerPresences[$0.id] as? TelegramUserPresence },
                          participantPresences: ((peerView.cachedData as? CachedGroupData)?.participants?.participants ?? []).lazy.compactMap { peerView.peerPresences[$0.peerId] as? TelegramUserPresence },
                          memberCount: (peerView.cachedData as? CachedChannelData).flatMap { preciseMemberCount ?? $0.participantsSummary.memberCount },
                          onlineMemberCount: onlineMemberCount, timeDifference: timeDifference, theme: theme, expanded: expanded, ignoreActivity: ignoreActivity)
}

public func stringStatus(peer: EnginePeer?, presence: EnginePeer.Presence? = nil, participantPresences: [EnginePeer.Presence] = [], memberCount: Int32? = nil, onlineMemberCount: Int32? = nil, timeDifference: TimeInterval, theme: PeerStatusStringTheme = PeerStatusStringTheme(), expanded: Bool = false, ignoreActivity: Bool = false) -> PeerStatusStringResult {
    peerStatusLine(peer: peer?._asPeer(), presence: presence?._asPresence(), participantPresences: participantPresences.lazy.map { $0._asPresence() }, memberCount: memberCount, onlineMemberCount: onlineMemberCount, timeDifference: { timeDifference }, theme: theme, expanded: expanded, ignoreActivity: ignoreActivity)
}

private func peerStatusLine(peer: EngineRawPeer?, presence: TelegramUserPresence?, participantPresences: some Sequence<TelegramUserPresence>, memberCount: Int32?, onlineMemberCount: Int32?, timeDifference: () -> TimeInterval, theme: PeerStatusStringTheme, expanded: Bool, ignoreActivity: Bool) -> PeerStatusStringResult {
    guard let peer else { return PeerStatusStringResult(title: "", status: "", theme: theme) }

    let title = peer.displayTitle
    func status(_ text: String, active: Bool = false, presence: TelegramUserPresence? = nil) -> PeerStatusStringResult {
        PeerStatusStringResult(title: title, status: text, theme: theme, statusColor: active && theme.highlightIfActivity ? theme.highlightColor : nil, presence: presence)
    }
    func memberStatus(_ text: String, onlineCount: Int) -> PeerStatusStringResult {
        guard onlineCount > 1 else { return status(text) }
        return status(text + ", " + L.peer.statusMemberOnline(onlineCount))
    }
    func nowTimestamp() -> Int32 {
        Int32(clamping: Int64(Date().timeIntervalSince1970))
    }

    if let user = peer as? TelegramUser {
        if let phone = user.phone, phone == "42777" || phone == "42470" || phone == "4240004" { return status(L.peer.serviceNotifications) }
        if user.id == repliesPeerId { return status(L.peer.repliesNotifications) }
        if user.flags.contains(.isSupport) { return status(L.presence.support) }
        if user.botInfo != nil {
            return status(user.subscriberCount.map { L.peer.statusUsers(Int($0)).replacingOccurrences(of: "\($0)", with: $0.formattedWithSeparator) } ?? L.presence.bot)
        }
        if let presence, !ignoreActivity {
            let (text, active, _) = userPresenceText(presence, timeDifference: timeDifference(), relativeTo: nowTimestamp(), expanded: expanded)
            return status(text, active: active, presence: presence)
        }
        return status(L.peer.statusRecently)
    }
    if let group = peer as? TelegramGroup {
        let now = nowTimestamp()
        let onlineCount = participantPresences.filter { if case .online = relativeUserPresenceStatus($0, timeDifference: timeDifference(), relativeTo: now) { true } else { false } }.count
        let count = group.participantCount
        return memberStatus(L.peer.statusMember(count).replacingOccurrences(of: "\(count)", with: count.formattedWithSeparator), onlineCount: onlineCount)
    }
    if let channel = peer as? TelegramChannel {
        guard let count = memberCount else {
            if case .broadcast = channel.info { return status(L.peer.statusChannel) }
            return status(L.peer.statusGroup)
        }
        let label = channel.isChannel ? L.peer.statusSubscribers(Int(count)) : (count > 0 ? L.peer.statusMember(Int(count)) : L.peer.statusGroup)
        let text = label.replacingOccurrences(of: "\(count)", with: count.formattedWithSeparator)
        if case .group = channel.info {
            return memberStatus(text, onlineCount: Int(onlineMemberCount ?? 0))
        }
        return status(text)
    }
    return PeerStatusStringResult(title: "", status: "", theme: theme)
}

public func peerViewMonoforumMainPeer(_ view: EngineRawPeerView) -> EngineRawPeer? {
    guard let channel = view.peers[view.peerId] as? TelegramChannel, channel.isMonoForum, let linkedId = channel.linkedMonoforumId else { return nil }
    return view.peers[linkedId]
}
