import Cocoa
import ColorPalette
import Strings
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import LoomAppKit; import ColorEquality

public struct PeerStatusStringTheme {
    public let titleFont: NSFont
    public let titleColor: NSColor
    public let statusFont: NSFont
    public let statusColor: NSColor
    public let highlightColor: NSColor
    public let highlightIfActivity: Bool

    public init(titleFont: NSFont = .normal(.title), titleColor: NSColor = theme.colors.text, statusFont: NSFont = .normal(.short), statusColor: NSColor = theme.colors.grayText, highlightColor: NSColor = theme.colors.accent, highlightIfActivity: Bool = true) {
        self.titleFont = titleFont
        self.titleColor = titleColor
        self.statusFont = statusFont
        self.statusColor = statusColor
        self.highlightColor = highlightColor
        self.highlightIfActivity = highlightIfActivity
    }

    public init(_ colors: ColorPalette, statusFont: NSFont = .normal(.short), highlightIfActivity: Bool = true) {
        self.init(titleFont: .normal(.title), titleColor: colors.text, statusFont: statusFont, statusColor: colors.grayText, highlightColor: colors.accent, highlightIfActivity: highlightIfActivity)
    }
}

public struct PeerStatusStringResult: ValueEquatable {
    public let title: String
    public let status: String
    public let titleFont: NSFont
    public let titleColor: NSColor
    public let statusFont: NSFont
    public let statusColor: NSColor
    public let presence: TelegramUserPresence?

    public init(title: String, status: String, theme: PeerStatusStringTheme, statusColor: NSColor? = nil, presence: TelegramUserPresence? = nil) {
        self.title = title
        self.status = status
        self.titleFont = theme.titleFont
        self.titleColor = theme.titleColor
        self.statusFont = theme.statusFont
        self.statusColor = statusColor ?? theme.statusColor
        self.presence = presence
    }

    private init(_ source: PeerStatusStringResult, title: String, status: String) {
        self.title = title
        self.status = status
        self.titleFont = source.titleFont
        self.titleColor = source.titleColor
        self.statusFont = source.statusFont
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
        title == rhs.title && status == rhs.status && titleFont == rhs.titleFont && titleColor == rhs.titleColor
            && statusFont == rhs.statusFont && statusColor == rhs.statusColor && arePeerPresencesEqual(presence, rhs.presence)
    }
}

public func stringStatus(for peerView: PeerView, context: any AccountContextProtocol, theme: PeerStatusStringTheme = PeerStatusStringTheme(), onlineMemberCount: Int32? = nil, memberCount preciseMemberCount: Int32? = nil, expanded: Bool = false, ignoreActivity: Bool = false) -> PeerStatusStringResult {
    stringStatus(for: peerView, timeDifference: { context.timeDifference }, theme: theme, onlineMemberCount: onlineMemberCount, memberCount: preciseMemberCount, expanded: expanded, ignoreActivity: ignoreActivity)
}

func stringStatus(for peerView: PeerView, timeDifference: () -> TimeInterval, theme: PeerStatusStringTheme, onlineMemberCount: Int32? = nil, memberCount preciseMemberCount: Int32? = nil, expanded: Bool = false, ignoreActivity: Bool = false) -> PeerStatusStringResult {
    let mainPeer = peerViewMainPeer(peerView)
    let peer = (mainPeer as? TelegramChannel)?.isMonoForum == true ? peerViewMonoforumMainPeer(peerView) : mainPeer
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
        Int32(clamping: Int64(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970))
    }

    if let user = peer as? TelegramUser {
        if let phone = user.phone, phone == "42777" || phone == "42470" || phone == "4240004" { return status(L.peer.serviceNotifications) }
        if user.id == repliesPeerId { return status(L.peer.repliesNotifications) }
        if user.flags.contains(.isSupport) { return status(L.presence.support) }
        if user.botInfo != nil {
            return status(user.subscriberCount.map { L.peer.statusUsers(Int($0)).replacingOccurrences(of: "\($0)", with: $0.formattedWithSeparator) } ?? L.presence.bot)
        }
        if let presence = peerView.peerPresences[peer.id] as? TelegramUserPresence, !ignoreActivity {
            let (text, active, _) = userPresenceText(presence, timeDifference: timeDifference(), relativeTo: nowTimestamp(), expanded: expanded)
            return status(text, active: active, presence: presence)
        }
        return status(L.peer.statusRecently)
    }
    if let group = peer as? TelegramGroup {
        var onlineCount = 0
        if let participants = (peerView.cachedData as? CachedGroupData)?.participants {
            let now = nowTimestamp()
            for participant in participants.participants {
                if let presence = peerView.peerPresences[participant.peerId] as? TelegramUserPresence,
                   case .online = relativeUserPresenceStatus(presence, timeDifference: timeDifference(), relativeTo: now) {
                    onlineCount += 1
                }
            }
        }
        let count = group.participantCount
        return memberStatus(L.peer.statusMember(count).replacingOccurrences(of: "\(count)", with: count.formattedWithSeparator), onlineCount: onlineCount)
    }
    if let channel = peer as? TelegramChannel {
        guard let cachedData = peerView.cachedData as? CachedChannelData,
              let count = preciseMemberCount ?? cachedData.participantsSummary.memberCount else {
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

public func peerViewMonoforumMainPeer(_ view: PeerView) -> Peer? {
    guard let channel = view.peers[view.peerId] as? TelegramChannel, channel.isMonoForum, let linkedId = channel.linkedMonoforumId else { return nil }
    return view.peers[linkedId]
}
