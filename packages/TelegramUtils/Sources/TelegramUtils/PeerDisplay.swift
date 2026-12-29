import LoomCore; import Foundation
import PeerDisplayName
import Postbox
import SwiftSignalKit
import TelegramCore
import LoomUI
#if SHARE
import TelegramThemeShare
#else
import TelegramTheme
#endif

public func peerDisplayLetters(_ peer: Peer) -> [String] {
    let letters = peer.displayLetters
    if letters.isEmpty, peer is TelegramUser, let first = L.peer.deletedUser.first {
        return [String(first).uppercased()]
    }
    return letters
}

public func peerIsChannelForum(_ peer: Peer) -> Bool {
    (peer as? TelegramChannel)?.flags.contains(.isForum) ?? false
}

extension ChatListFilterPeerCategories {
    public static let excludeRead = ChatListFilterPeerCategories(rawValue: 1 << 6)
    public static let excludeMuted = ChatListFilterPeerCategories(rawValue: 1 << 7)
    public static let excludeArchived = ChatListFilterPeerCategories(rawValue: 1 << 8)
    public static let existingChats = ChatListFilterPeerCategories(rawValue: 1 << 9)
    public static let newChats = ChatListFilterPeerCategories(rawValue: 1 << 10)
    public static let premiumUsers = ChatListFilterPeerCategories(rawValue: 1 << 11)
    public static let miniApps = ChatListFilterPeerCategories(rawValue: 1 << 12)
    public static let Namespace: Int32 = 7
}

public final class TelegramStoryRepostPeerObject: SyntheticPeer {
    public var id: PeerId
    public func isEqual(_ other: Peer) -> Bool { other is TelegramStoryRepostPeerObject }

    public init() {
        self.id = PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(1000))
    }

    public init(decoder: PostboxDecoder) {
        self.id = PeerId(0)
    }

    public var displayTitle: String? { L.peer.reportStory }

    public var icon: EmptyAvatartType? {
        .icon(colors: (theme.colors.peerColors(4).top.cgColor, theme.colors.peerColors(4).bottom.cgColor), icon: themeImage(.iconStoryRepost).precomposed(), iconSize: NSMakeSize(36, 36), cornerRadius: nil)
    }
}

public final class TelegramFilterCategory: SyntheticPeer {
    private static let badges: [ChatListFilterPeerCategories.RawValue: (title: () -> String, colorIndex: Int?, icon: () -> LoomPixelImage)] = [
        ChatListFilterPeerCategories.contacts.rawValue: ({ L.chatList.filterContacts }, 5, { theme.icons[.chat_filter_private_chats_avatar] }),
        ChatListFilterPeerCategories.nonContacts.rawValue: ({ L.chatList.filterNonContacts }, 1, { theme.icons[.chat_filter_non_contacts_avatar] }),
        ChatListFilterPeerCategories.groups.rawValue: ({ L.chatList.filterGroups }, 2, { theme.icons[.chat_filter_large_groups_avatar] }),
        ChatListFilterPeerCategories.channels.rawValue: ({ L.chatList.filterChannels }, 0, { theme.icons[.chat_filter_channels_avatar] }),
        ChatListFilterPeerCategories.bots.rawValue: ({ L.chatList.filterBots }, 6, { theme.icons[.chat_filter_bots_avatar] }),
        ChatListFilterPeerCategories.excludeRead.rawValue: ({ L.chatList.filterReadChats }, 3, { theme.icons[.chat_filter_read_avatar] }),
        ChatListFilterPeerCategories.excludeMuted.rawValue: ({ L.chatList.filterMutedChats }, 0, { theme.icons[.chat_filter_muted_avatar] }),
        ChatListFilterPeerCategories.excludeArchived.rawValue: ({ L.chatList.filterArchive }, 5, { theme.icons[.chat_filter_archive_avatar] }),
        ChatListFilterPeerCategories.existingChats.rawValue: ({ L.chatList.filterExistingChats }, 2, { theme.icons[.chat_filter_existing_chats] }),
        ChatListFilterPeerCategories.newChats.rawValue: ({ L.chatList.filterNewChats }, 2, { theme.icons[.chat_filter_new_chats] }),
        ChatListFilterPeerCategories.premiumUsers.rawValue: ({ L.chatList.filterPremiumUsers }, nil, { themeImage(.iconPeerPremium).precomposed(.white) }),
        ChatListFilterPeerCategories.miniApps.rawValue: ({ L.chatList.filterMiniApps }, nil, { themeImage(.iconFilterBots).precomposed(.white) }),
    ]

    public var id: PeerId
    public let category: ChatListFilterPeerCategories

    public func isEqual(_ other: Peer) -> Bool {
        (other as? TelegramFilterCategory)?.category == category
    }

    public init(category: ChatListFilterPeerCategories) {
        self.id = PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(Int64(category.rawValue)))
        self.category = category
    }

    public init(decoder: PostboxDecoder) {
        self.id = PeerId(0)
        self.category = []
    }

    public var displayTitle: String? { Self.badges[category.rawValue]?.title() }

    public var icon: EmptyAvatartType? {
        guard let badge = Self.badges[category.rawValue] else { return nil }
        if let colorIndex = badge.colorIndex {
            return .icon(colors: (theme.colors.peerColors(colorIndex).top.cgColor, theme.colors.peerColors(colorIndex).bottom.cgColor), icon: badge.icon(), iconSize: NSMakeSize(24, 24), cornerRadius: nil)
        }
        return .icon(colors: (top: premiumGradient[1].cgColor, bottom: premiumGradient[0].cgColor), icon: badge.icon(), iconSize: NSMakeSize(20, 20), cornerRadius: 8)
    }
}

private protocol SyntheticPeer: Peer {}

extension SyntheticPeer {
    public var timeoutAttribute: UInt32? { nil }
    public var indexName: PeerIndexNameRepresentation { .title(title: "", addressNames: [""]) }
    public var associatedPeerId: PeerId? { nil }
    public var associatedMediaIds: [MediaId]? { nil }
    public var notificationSettingsPeerId: PeerId? { nil }
    public func encode(_ encoder: PostboxEncoder) {}
}

extension Peer {
    public var webUrlRestricted: Bool { EnginePeer(self).hasBannedRights([.banEmbedLinks]) }
    public var hasVideo: Bool { profileImageRepresentations.first?.hasVideo ?? false }
    public var sendPaidMessageStars: StarsAmount? { (self as? TelegramChannel)?.sendPaidMessageStars }
    public var isCommunity: Bool { self is TelegramCommunity }

    public var displayTitle: String { PeerDisplayRule.title(self, other: { $0.syntheticDisplayTitle }) }

    public func chatTitle(for accountPeerId: PeerId) -> String { id == accountPeerId ? L.peer.savedMessages : displayTitle }

    public var rawDisplayTitle: String { PeerDisplayRule.raw(self) }

    public var compactDisplayTitle: String { PeerDisplayRule.compact(self, other: { $0.syntheticDisplayTitle }) }

    private var syntheticDisplayTitle: String? {
        if let filter = self as? TelegramFilterCategory, let folder = filter.displayTitle, !folder.isEmpty { return folder }
        if let repost = self as? TelegramStoryRepostPeerObject { return repost.displayTitle ?? "" }
        return nil
    }

    public var emptyAvatar: EmptyAvatartType? {
        (self as? TelegramFilterCategory)?.icon ?? (self as? TelegramStoryRepostPeerObject)?.icon
    }
}

extension EnginePeer {
    public var displayTitle: String { _asPeer().displayTitle }
}

extension PeerId {
    public static func _optionalInternalFromInt64Value(_ id: Int64) -> PeerId.Id? {
        if id < 0 ? Int32(exactly: id) == nil : id > 0x00ffffffffffffff { return nil }
        return PeerId.Id._internalFromInt64Value(id)
    }
}

public struct StoryInitialIndex {
    public let peerId: PeerId
    public let id: Int32?
    public let messageId: MessageId?
    public let transitionSlot: ((PeerId, MessageId?, Int32?) -> ObjectIdentifier?)?
    public let setProgress: ((Signal<Never, NoError>) -> Void)?
    public let unavailable: (() -> Void)?
    public init(peerId: PeerId, id: Int32?, messageId: MessageId?, transitionSlot: ((PeerId, MessageId?, Int32?) -> ObjectIdentifier?)? = nil, setProgress: ((Signal<Never, NoError>) -> Void)? = nil, unavailable: (() -> Void)? = nil) {
        self.peerId = peerId
        self.id = id
        self.messageId = messageId
        self.transitionSlot = transitionSlot
        self.setProgress = setProgress
        self.unavailable = unavailable
    }
}
