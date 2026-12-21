import Foundation
import TelegramCore
import SwiftSignalKit
import Postbox
import HostedRows
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import LoomCore

protocol PeerInfoState {}

protocol PeerInfoEntry {
    var stableId: AnyHashable { get }
    func isEqual(to: PeerInfoEntry) -> Bool
    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool
    func item<C: AccountContextProtocol>(initialSize:NSSize, arguments:PeerInfoArguments<C>) -> HostedRowItem
}


struct PeerInfoEntryHeader: Equatable {
    let view: PeerView
    private let matchesSingleMissingPeer: Bool

    init(view: PeerView, matchesSingleMissingPeer: Bool = false) {
        self.view = view
        self.matchesSingleMissingPeer = matchesSingleMissingPeer
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.matchesSingleMissingPeer == rhs.matchesSingleMissingPeer &&
            peerInfoEntryHeaderMatches(lhs.view, rhs.view, matchesSingleMissingPeer: lhs.matchesSingleMissingPeer)
    }
}

struct PeerInfoEntryMedia: Equatable {
    let controller: PeerMediaControllerHandle
    let isVisible: Bool
    let directory: LoomRecord?
    let previews: [PeerMediaTabsGift]

    init(controller: any PeerMediaProfileBlock, isVisible: Bool, tabs: PeerMediaTabsData, bot: Bool = false) {
        self.controller = PeerMediaControllerHandle(controller)
        self.isVisible = isVisible
        self.previews = tabs.previews
        self.directory = tabs.counts.map { counts in PeerInfoStructure.record("mediaDirectory", [
            "ids": .list(tabs.collections.map { .int(Int($0.rawValue)) }), "counts": .record(Dictionary(uniqueKeysWithValues: counts.map { (String($0.key), Value.int(Int($0.value))) })),
            "visible": .bool(isVisible), "bot": .bool(bot)
        ]) }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isVisible == rhs.isVisible && lhs.directory == rhs.directory && lhs.previews == rhs.previews
    }
}

func peerInfoEntryHeaderMatches(_ lhs: PeerView, _ rhs: PeerView, matchesSingleMissingPeer: Bool = false) -> Bool {
    let lhsPeer = peerViewMainPeer(lhs)
    let rhsPeer = peerViewMainPeer(rhs)
    if let lhsPeer, let rhsPeer {
        guard lhsPeer.isEqual(rhsPeer) else { return false }
    } else if (lhsPeer == nil) == (rhsPeer == nil) {
        if matchesSingleMissingPeer { return false }
    } else if !matchesSingleMissingPeer {
        return false
    }

    if let lhsSettings = lhs.notificationSettings, let rhsSettings = rhs.notificationSettings {
        guard lhsSettings.isEqual(to: rhsSettings) else { return false }
    } else if (lhs.notificationSettings != nil) != (rhs.notificationSettings != nil) {
        return false
    }

    if let lhsData = lhs.cachedData, let rhsData = rhs.cachedData {
        return lhsData.isEqual(to: rhsData)
    }
    return (lhs.cachedData == nil) == (rhs.cachedData == nil)
}


func peerInfoEntries<Context: AccountContextProtocol>(view: PeerView, threadData: MessageHistoryThreadData?, threadPeer: EnginePeer?, arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData, inviteLinksCount: Int32, joinRequestsCount: Int32, availableReactions: AvailableReactions?, source: PeerInfoSession<Context>.Source, stories: PeerExpiringStoryListContext.State?, personalChannel: UserInfoPersonalChannel?, revenueState: StarsRevenueStatsContextState?, tonRevenueState: StarsRevenueStatsContextState?, webAppLocationAllowed: Bool?, savedMuicProfileState: ProfileSavedMusicContext.State?, globalNotificationSettings: GlobalNotificationSettings) -> [PeerInfoEntry] {
    if let threadData {
        return topicInfoEntries(view: view, threadData: threadData, threadPeer: threadPeer, arguments: arguments, mediaTabsData: mediaTabsData)
    }
    guard !(arguments is TopicInfoArguments<Context>), let peer = peerViewMainPeer(view) else { return [] }
    let mutedByDefault = !globalNotificationSettings.postboxAccessor.defaultIncludePeer(peer)
    let entries: [PeerInfoEntry]
    if peer is TelegramUser {
        entries = userInfoEntries(view: view, arguments: arguments, mediaTabsData: mediaTabsData, source: source, stories: stories, personalChannel: personalChannel, revenueState: revenueState, tonRevenueState: tonRevenueState, webAppLocationAllowed: webAppLocationAllowed, savedMuicProfileState: savedMuicProfileState, mutedByDefault: mutedByDefault, accountPeerId: arguments.context.account.peerId)
    } else if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
        entries = channelInfoEntries(view: view, arguments: arguments, mediaTabsData: mediaTabsData, inviteLinksCount: inviteLinksCount, joinRequestsCount: joinRequestsCount, availableReactions: availableReactions, stories: stories, revenueState: revenueState, tonRevenueState: tonRevenueState, mutedByDefault: mutedByDefault)
    } else if peer is TelegramGroup || peer is TelegramChannel {
        entries = groupInfoEntries(view: view, arguments: arguments, mediaTabsData: mediaTabsData, inviteLinksCount: inviteLinksCount, joinRequestsCount: joinRequestsCount, availableReactions: availableReactions, revenueState: revenueState, mutedByDefault: mutedByDefault)
    } else {
        return []
    }
    return PeerInfoLoomEditEntry.replace(entries, arguments: arguments, view: view)
}

func profileMayEdit(_ peer: Peer?, isContact: Bool = false, peerId: PeerId, accountId: PeerId,
                    threadOwned: Bool? = nil, hasThreadPeer: Bool = false) -> Bool {
    guard let peer else { return false }
    let channel = peer as? TelegramChannel
    let group = peer as? TelegramGroup
    let access = group?.groupAccess
    return PeerInfoStructure.resolve("mayEdit", .record([
        "channel": .bool(channel != nil), "supergroup": .bool(peer.isSupergroup), "admin": .bool(peer.isAdmin),
        "manageTopics": .bool(channel?.adminRights?.rights.contains(.canManageTopics) == true),
        "threadOwned": threadOwned.map(Value.bool) ?? .null, "hasThreadPeer": .bool(hasThreadPeer),
        "basic": .bool(group != nil), "basicMember": .bool(group?.role == .member),
        "editInfo": .bool(access?.canEditGroupInfo == true), "editMembers": .bool(access?.canEditMembers == true),
        "user": .bool(peer is TelegramUser), "bot": .bool(peer.isBot), "editableBot": .bool(peer.botInfo?.flags.contains(.canEdit) == true),
        "contact": .bool(isContact), "secret": .bool(peerId.namespace == Namespaces.Peer.SecretChat), "own": .bool(accountId == peerId),
    ])) == .bool(true)
}

func peerInfoRevenueAccess(_ peer: Peer) -> (stars: Bool, ton: Bool) {
    #if DEBUG
    let debug = true
    #else
    let debug = false
    #endif
    let plan = PeerInfoStructure.record("revenueAccess", [
        "bot": .bool(peer.isBot), "editableBot": .bool(peer.botInfo?.flags.contains(.canEdit) == true),
        "debug": .bool(debug), "admin": .bool(peer.isAdmin),
        "broadcast": .bool(peer.isChannel), "supergroup": .bool(peer.isSupergroup),
    ])
    return (plan["stars"] == .bool(true), plan["ton"] == .bool(true))
}

struct PeerInfoPlacement: Equatable {
    let section: Int
    let position: PeerInfoViewType
    let id: Int
    let order: Int
    let action: PeerInfoEditActionKind?
    var role: LoomRecord = [:]
    var input: LoomRecord? = nil
    var noteEntities: [MessageTextEntity] = []
}

protocol PeerInfoPlannedRow: PeerInfoEntry, Equatable, PeerInfoEditRow {
    associatedtype Content
    var placement: PeerInfoPlacement { get }
    init(placement: PeerInfoPlacement, content: Content)
}

extension PeerInfoPlannedRow {
    var sectionId: Int { placement.section }
    var viewType: PeerInfoViewType { placement.position }
    var sortIndex: Int { placement.order }
    var stableId: AnyHashable { placement.id }
    var editActionKind: PeerInfoEditActionKind? { placement.action }

    func isEqual(to entry: PeerInfoEntry) -> Bool {
        (entry as? Self) == self
    }

    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool {
        if let first = (entry as? PeerInfoLoomRowsEntry)?.rows.first {
            return isOrderedBefore(first)
        }
        guard let other = entry as? Self else { return false }
        return sortIndex < other.sortIndex
    }
    var editorTitle: String { placement.role["title"]?.asString ?? "" }

    func editorAction(_ size: NSSize, _ action: @escaping () -> Void, type: PeerInfoInteractedType? = nil) -> PeerInfoActionRowItem {
        let role = placement.role
        let destructive = role["destructive"] == .bool(true)
        let accessory: PeerInfoInteractedType
        if let type { accessory = type }
        else if let value = role["context"]?.asString { accessory = .context(value) }
        else if let count = role["badge"]?.asString { accessory = .badge(count, theme.colors.redUI) }
        else if let detail = role["detail"]?.asString { accessory = .nextContext(detail) }
        else { accessory = destructive ? .none : .next }
        return PeerInfoActionRowItem(size, stableId: stableId.hashValue, name: editorTitle, nameColor: destructive ? theme.colors.redUI : theme.colors.text,
                                     type: accessory, viewType: viewType, action: action, boostLevelBadge: role["boost"]?.asInt)
    }

    static func entries(_ plan: LoomRecord, noteEntities: [MessageTextEntity] = [], content: (String) -> Content?) -> [PeerInfoEntry] {
        let roles = PeerInfoHeaderInk.record(plan["roles"])
        let inputs: LoomRecord = if case let .record(values)? = plan["inputs"] { values } else { [:] }
        var result: [PeerInfoEntry] = []
        for value in plan["blocks"]?.asList ?? [] {
            guard case let .record(block) = value else { continue }
            let rows = (block["rows"]?.asList ?? []).compactMap { cell -> Self? in
                guard case let .record(data) = cell, let key = data["key"]?.asString, let content = content(key),
                      let section = data["section"]?.asInt, let id = data["id"]?.asInt, let order = data["order"]?.asInt,
                      let position = data["position"]?.asString.flatMap({ PeerInfoViewType.positions[$0] }) else { return nil }
                let action = data["action"]?.asString.flatMap(PeerInfoEditActionKind.init(rawValue:))
                let input: LoomRecord? = if case let .record(value)? = inputs[key] { value } else { nil }
                var role = PeerInfoHeaderInk.record(roles[key])
                if action == .row { role["editor"] = .string(key) }
                if let height = data["editorHeight"] { role["height"] = height }
                let placement = PeerInfoPlacement(section: section, position: position, id: id, order: order, action: action,
                                                  role: role, input: input, noteEntities: input?["id"] == .string("note") ? noteEntities : [])
                return Self(placement: placement, content: content)
            }
            if let id = block["id"]?.asInt, !rows.isEmpty {
                result.append(PeerInfoLoomRowsEntry(id: id, rows: rows, preservesLegacyActions: block["card"] == .bool(true)))
            } else {
                result.append(contentsOf: rows)
            }
        }
        return result
    }
}

func peerInfoProfileUsernames(_ peer: Peer) -> [UserInfoAddress] {
    let active = peer.usernames.filter(\.isActive).map { UserInfoAddress(username: $0.username) }
    guard active.isEmpty, let address = peer.addressName else { return active }
    return [.init(username: address)]
}

func peerInfoCountText(_ count: Int32?) -> String {
    count.flatMap { $0 > 0 ? "\($0)" : nil } ?? ""
}

enum PeerInfoSharedRows {
    static func scam<Context: AccountContextProtocol>(_ size: NSSize, stableId: Int, title: String, text: String, viewType: PeerInfoViewType, context: Context) -> TextAndLabelItem {
        TextAndLabelItem(size, stableId: stableId, label: title, copyMenuText: L.text.copy, labelColor: theme.colors.redUI, text: text, context: context, viewType: viewType, profileStyle: true, detectLinks: false)
    }

    static func about<Context: AccountContextProtocol>(_ size: NSSize, stableId: Int, label: String, text: String, viewType: PeerInfoViewType, arguments: PeerInfoArguments<Context>, launchApp: (() -> Void)? = nil, launchAppTitle: String? = nil) -> TextAndLabelItem {
        TextAndLabelItem(size, stableId: stableId, label: label, copyMenuText: L.text.copyLabelAbout, text: text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks: true, openInfo: { [weak arguments] peerId, toChat, postId, _ in
            arguments?.openPeer(peerId, toChat: toChat, postId: postId)
        }, hashtag: { hashtag in
            arguments.context.bindings.globalSearch(hashtag, arguments.peerId, nil)
        }, launchApp: launchApp, launchAppTitle: launchAppTitle, canTranslate: true)
    }

    static func balance<Context: AccountContextProtocol>(_ size: NSSize, stableId: Int, ton: String?, stars: String?, canSeeTon: Bool, canSeeStars: Bool, viewType: PeerInfoViewType, arguments: PeerInfoArguments<Context>, customTheme: PeerInfoRowTheme?) -> PeerInfoActionRowItem {
        PeerInfoActionRowItem(size, stableId: stableId, name: L.peerInfo.botEditBalance, icon: theme.icons[.peerInfoBalance], type: .balance(PeerInfoBalancePart.managed(ton: ton, stars: stars)), viewType: viewType, action: { arguments.openStats(canSeeTon: canSeeTon, canSeeStars: canSeeStars) }, customTheme: customTheme)
    }

    static func media<Context: AccountContextProtocol>(_ size: NSSize, stableId: Int, media: PeerInfoEntryMedia, viewType: PeerInfoViewType, arguments: PeerInfoArguments<Context>) -> PeerMediaBlockRowItem {
        let item = PeerMediaBlockRowItem(size, stableId: stableId, controller: media.controller.controller, isVisible: media.isVisible, viewType: viewType)
        item.directory = media.directory
        item.previews = media.previews
        item.openDirectory = { [weak arguments, weak item] id in
            guard let arguments, let profile = item?.controller as? PeerMediaLoomProfileBlock<Context>,
                  let raw = Int32(exactly: id), let page = profile.library.directoryPage(raw) else { return }
            if arguments.sidebar, let pane = arguments.getController?()?.page?.navigationController {
                page.set("sidePanel", .bool(true))
                pane.push(page)
            } else { arguments.pushViewController(page) }
        }
        return item
    }
}

final class PeerInfoPresentationLocalization: LoomEnvironment {
    static let shared = PeerInfoPresentationLocalization()

    func localized(_ key: String) -> String {
        translate(key: key, [])
    }

    func formatted(_ key: String, _ arguments: [Value]) -> String? {
        translate(key: key, arguments.map { value -> CVarArg in
            if case let .int(number) = value { return number }
            return value.text
        })
    }
}

func peerInfoReactionTitle(_ allowed: PeerAllowedReactions?, availableReactions: AvailableReactions?,
                           showsAllWhenEverythingEnabled: Bool = false) -> String {
    let selection: Value
    switch allowed {
    case .all?: selection = .string("all")
    case .empty?: selection = .string("empty")
    case let .limited(reactions)?: selection = .int(reactions.count)
    case nil: selection = .null
    }
    let available: Value = availableReactions.map { .list($0.reactions.map { .bool($0.isEnabled) }) } ?? .null
    return PeerInfoStructure.resolve("reactions", .record([
        "selection": selection, "available": available,
        "allWhenFull": .bool(showsAllWhenEverythingEnabled),
    ]), document: "peer.info.header-policy", environment: PeerInfoPresentationLocalization.shared).asString ?? ""
}
