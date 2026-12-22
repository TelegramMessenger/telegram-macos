import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramIconsTheme
import LoomAppKit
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
        .icon(colors: theme.colors.peerColors(4), icon: TelegramThemeHooks.shared.image(.iconStoryRepost).precomposed(), iconSize: NSMakeSize(36, 36), cornerRadius: nil)
    }
}

enum FilterBadgeIcon: Hashable {
    case themed(TelegramIconsTheme.Key, colorIndex: Int)
    case premium(TelegramThemeImage)
}

public final class TelegramFilterCategory: SyntheticPeer {
    static let badges: [ChatListFilterPeerCategories.RawValue: (title: () -> String, icon: FilterBadgeIcon)] = [
        ChatListFilterPeerCategories.contacts.rawValue: ({ L.chatList.filterContacts }, .themed(.chat_filter_private_chats_avatar, colorIndex: 5)),
        ChatListFilterPeerCategories.nonContacts.rawValue: ({ L.chatList.filterNonContacts }, .themed(.chat_filter_non_contacts_avatar, colorIndex: 1)),
        ChatListFilterPeerCategories.groups.rawValue: ({ L.chatList.filterGroups }, .themed(.chat_filter_large_groups_avatar, colorIndex: 2)),
        ChatListFilterPeerCategories.channels.rawValue: ({ L.chatList.filterChannels }, .themed(.chat_filter_channels_avatar, colorIndex: 0)),
        ChatListFilterPeerCategories.bots.rawValue: ({ L.chatList.filterBots }, .themed(.chat_filter_bots_avatar, colorIndex: 6)),
        ChatListFilterPeerCategories.excludeRead.rawValue: ({ L.chatList.filterReadChats }, .themed(.chat_filter_read_avatar, colorIndex: 3)),
        ChatListFilterPeerCategories.excludeMuted.rawValue: ({ L.chatList.filterMutedChats }, .themed(.chat_filter_muted_avatar, colorIndex: 0)),
        ChatListFilterPeerCategories.excludeArchived.rawValue: ({ L.chatList.filterArchive }, .themed(.chat_filter_archive_avatar, colorIndex: 5)),
        ChatListFilterPeerCategories.existingChats.rawValue: ({ L.chatList.filterExistingChats }, .themed(.chat_filter_existing_chats, colorIndex: 2)),
        ChatListFilterPeerCategories.newChats.rawValue: ({ L.chatList.filterNewChats }, .themed(.chat_filter_new_chats, colorIndex: 2)),
        ChatListFilterPeerCategories.premiumUsers.rawValue: ({ L.chatList.filterPremiumUsers }, .premium(.iconPeerPremium)),
        ChatListFilterPeerCategories.miniApps.rawValue: ({ L.chatList.filterMiniApps }, .premium(.iconFilterBots)),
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
        switch Self.badges[category.rawValue]?.icon {
        case let .themed(key, colorIndex)?:
            return .icon(colors: theme.colors.peerColors(colorIndex), icon: theme.icons[key], iconSize: NSMakeSize(24, 24), cornerRadius: nil)
        case let .premium(image)?:
            return .icon(colors: (top: premiumGradient[1], bottom: premiumGradient[0]), icon: TelegramThemeHooks.shared.image(image).precomposed(.white), iconSize: NSMakeSize(20, 20), cornerRadius: 8)
        case nil:
            return nil
        }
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
    public var webUrlRestricted: Bool { hasBannedRights([.banEmbedLinks]) }
    public var hasVideo: Bool { profileImageRepresentations.first?.hasVideo ?? false }
    public var sendPaidMessageStars: StarsAmount? { (self as? TelegramChannel)?.sendPaidMessageStars }
    public var isCommunity: Bool { self is TelegramCommunity }

    public var displayTitle: String {
        if let user = self as? TelegramUser {
            if user.id.isAnonymousSavedMessages { return L.chatList.authorHidden }
            if user.firstName == nil && user.lastName == nil { return L.peer.deletedUser }
            let name = user.joinedDisplayName
            if !name.isEmpty { return name }
            return user.phone.flatMap { $0.isEmpty ? nil : $0 } ?? " "
        }
        let title = rawNonUserDisplayTitle
        if !title.isEmpty { return title }
        if let filter = self as? TelegramFilterCategory, let folder = filter.displayTitle, !folder.isEmpty { return folder }
        if let repost = self as? TelegramStoryRepostPeerObject { return repost.displayTitle ?? "" }
        return " "
    }

    public var rawDisplayTitle: String {
        (self as? TelegramUser)?.joinedDisplayName ?? rawNonUserDisplayTitle
    }

    private var rawNonUserDisplayTitle: String {
        switch self {
        case let group as TelegramGroup: return group.title
        case let channel as TelegramChannel: return channel.title
        case let community as TelegramCommunity: return community.title
        default: return ""
        }
    }

    public var compactDisplayTitle: String {
        guard let user = self as? TelegramUser else { return displayTitle }
        if user.id.isAnonymousSavedMessages { return L.chatList.authorHidden }
        if let firstName = user.firstName, !firstName.isEmpty { return firstName }
        if let lastName = user.lastName, !lastName.isEmpty { return lastName }
        if let phone = user.phone, !phone.isEmpty { return phone }
        return (user.firstName == nil && user.lastName == nil) ? L.peer.deletedUser : " "
    }

    public var emptyAvatar: EmptyAvatartType? {
        (self as? TelegramFilterCategory)?.icon ?? (self as? TelegramStoryRepostPeerObject)?.icon
    }
}

private extension TelegramUser {
    var joinedDisplayName: String {
        if let firstName, let lastName { return firstName + " " + lastName }
        return firstName ?? lastName ?? ""
    }
}

extension PeerId {
    public static func _optionalInternalFromInt64Value(_ id: Int64) -> PeerId.Id? {
        if id < 0 && Int32(exactly: id) == nil { return nil }
        return PeerId.Id._internalFromInt64Value(id)
    }
}

public struct StoryInitialIndex {
    public let peerId: PeerId
    public let id: Int32?
    public let messageId: MessageId?
    public let transitionSlot: ((PeerId, MessageId?, Int32?) -> ObjectIdentifier?)?
    public let setProgress: ((Signal<Never, NoError>) -> Void)?
    public init(peerId: PeerId, id: Int32?, messageId: MessageId?, transitionSlot: ((PeerId, MessageId?, Int32?) -> ObjectIdentifier?)? = nil, setProgress: ((Signal<Never, NoError>) -> Void)? = nil) {
        self.peerId = peerId
        self.id = id
        self.messageId = messageId
        self.transitionSlot = transitionSlot
        self.setProgress = setProgress
    }
}
