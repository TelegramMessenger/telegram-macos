import Foundation
import TelegramCore
import SwiftSignalKit
import HostedRows
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import LoomCore
import LoomUI
import PlatformServices
import PeerInfoRules

protocol PeerInfoState {}

struct PeerInfoEntry: Comparable {
    struct Content {
        let facts: [any Equatable]
        let id: AnyHashable?
        let build: (PeerInfoEntry, NSSize) -> HostedRowItem

        init(_ facts: [any Equatable] = [], id: AnyHashable? = nil, build: @escaping (PeerInfoEntry, NSSize) -> HostedRowItem) {
            (self.facts, self.id, self.build) = (facts, id, build)
        }
    }

    var placement = PeerInfoPlacement()
    var rows: [PeerInfoEntry] = []
    var isEditing = false
    let content: Content

    var stableId: AnyHashable { content.id ?? AnyHashable(placement.id) }
    var viewType: PeerInfoViewType { placement.position }
    var title: String { placement.role["title"]?.asString ?? "" }
    private var order: Int { rows.first?.order ?? placement.order }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isEditing == rhs.isEditing && lhs.stableId == rhs.stableId && lhs.placement == rhs.placement
            && lhs.content.facts.count == rhs.content.facts.count && zip(lhs.content.facts, rhs.content.facts).allSatisfy { $0.matches($1) }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.order < rhs.order }

    func item(_ size: NSSize) -> HostedRowItem {
        let item = content.build(self, size)
        if !(item is PeerInfoPageHeaderRow), !(item is PeerMediaBlockRowItem) { PeerInfoCardAppearance.applyCardLayout(to: item) }
        return item
    }

    func row(_ size: NSSize) -> PeerInfoRowItem? {
        let item = item(size) as? PeerInfoRowItem
        item?.profileRole = placement.role
        return item
    }
}

private extension Equatable {
    func matches(_ other: any Equatable) -> Bool { type(of: other) == Self.self && (other as? Self) == self }
}

struct PeerInfoEntryHeader: Equatable {
    let view: EngineRawPeerView
    private let matchesSingleMissingPeer: Bool

    init(view: EngineRawPeerView, matchesSingleMissingPeer: Bool = false) {
        self.view = view
        self.matchesSingleMissingPeer = matchesSingleMissingPeer
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.matchesSingleMissingPeer == rhs.matchesSingleMissingPeer &&
            peerInfoEntryHeaderMatches(lhs.view, rhs.view, matchesSingleMissingPeer: lhs.matchesSingleMissingPeer)
    }
}

func peerInfoEntryHeaderMatches(_ lhs: EngineRawPeerView, _ rhs: EngineRawPeerView, matchesSingleMissingPeer: Bool = false) -> Bool {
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


func peerInfoEntries<Context: AccountContextProtocol>(view: EngineRawPeerView, threadData: MessageHistoryThreadData?, threadPeer: EnginePeer?, arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData, inviteLinksCount: Int32, joinRequestsCount: Int32, availableReactions: AvailableReactions?, source: PeerInfoSession<Context>.Source, stories: PeerExpiringStoryListContext.State?, personalChannel: UserInfoPersonalChannel?, revenueState: StarsRevenueStatsContextState?, tonRevenueState: StarsRevenueStatsContextState?, webAppLocationAllowed: Bool?, savedMuicProfileState: ProfileSavedMusicContext.State?, globalNotificationSettings: GlobalNotificationSettings) -> [PeerInfoEntry] {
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
    return PeerInfoEditBlock.replace(entries, arguments: arguments, mainPeer: peerViewMainPeer(view).map(EnginePeer.init), peerIsContact: view.peerIsContact)
}

func profileMayEdit(_ peer: EngineRawPeer?, isContact: Bool = false, peerId: EnginePeer.Id, accountId: EnginePeer.Id,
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

func peerInfoRevenueAccess(_ peer: EngineRawPeer) -> (stars: Bool, ton: Bool) {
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
    var section = 0
    var position: PeerInfoViewType = .legacy
    var id = 0
    var order = 0
    var action: PeerInfoEditActionKind? = nil
    var key = ""
    var role: LoomRecord = [:]
    var input: LoomRecord? = nil
    var noteEntities: [MessageTextEntity] = []
}

extension PeerInfoEntry.Content {
    static func action<Context: AccountContextProtocol>(_ arguments: PeerInfoArguments<Context>, _ facts: [any Equatable] = [], role update: @escaping (LoomRecord) -> LoomRecord = { $0 }, avatarPeer: EngineRawPeer? = nil,
                                                        balance: [PeerInfoBalancePart]? = nil, menuItems: (() -> [ContextMenuItem])? = nil, inviteMember: (() -> Void)? = nil, identicon: SecretChatKeyFingerprint? = nil, run: (() -> Void)? = nil) -> Self {
        Self(facts) { entry, size in
            let role = update(entry.placement.role), key = entry.placement.key
            let amount = role["amount"]?.asString.map { [PeerInfoBalancePart(currency: key == "ton" ? .ton : .stars, text: $0)] }
            return PeerInfoActionRowItem(size, stableId: entry.stableId.hashValue, role: role, avatarPeer: avatarPeer.map(EnginePeer.init), balance: balance ?? amount, viewType: entry.viewType,
                                         action: run ?? { arguments.perform(key, role) }, menuItems: menuItems, inviteMember: inviteMember, identicon: identicon)
        }
    }

    static func gap(_ height: @escaping @autoclosure () -> CGFloat) -> Self {
        Self { PeerInfoRowItem($1, height: height(), stableId: $0.stableId.hashValue, viewType: .separator) }
    }

    static func header<Context: AccountContextProtocol>(_ arguments: PeerInfoArguments<Context>, _ view: PeerInfoEntryHeader, editing: Bool = false, photo: PeerInfoUpdatingPhotoState? = nil,
                                                        stories: PeerExpiringStoryListContext.State? = nil, music: ProfileSavedMusicContext.State? = nil, isAgent: Bool = false, mutedByDefault: Bool = false,
                                                        thread: MessageHistoryThreadData? = nil, threadId: Int64? = nil, threadPeer: EnginePeer? = nil,
                                                        updatePhoto: @escaping (LoomPixelImage?, PlatformInputEvent?) -> Void = { _, _ in }) -> Self {
        Self([view, editing, photo, stories, music, isAgent, mutedByDefault, thread, threadId, threadPeer]) { entry, size in
            PeerInfoProfileHeader(size, stableId: entry.stableId.hashValue, context: arguments.context, arguments: arguments, peerView: view.view, threadData: thread, threadId: threadId, stories: stories,
                                  viewType: entry.viewType, editing: editing, updatingPhotoState: photo, updatePhoto: updatePhoto, giftsContext: arguments.getStarGiftsContext?(), threadPeer: threadPeer,
                                  savedMusic: music, profileSavedMusic: arguments.getSavedMusicContext?(), isAgent: isAgent, mutedByDefault: mutedByDefault)
        }
    }

    static func about<Context: AccountContextProtocol>(_ arguments: PeerInfoArguments<Context>, _ text: String, searchesHere: Bool = true, onlyInApp: Bool = false,
                                                       launch: (() -> Void)? = nil, launchTitle: @escaping (LoomRecord) -> String? = { _ in nil }) -> Self {
        Self([text, searchesHere, onlyInApp, launch != nil]) { [arguments] entry, size in
            TextAndLabelItem(size, stableId: entry.stableId.hashValue, label: entry.title, copyMenuText: entry.placement.role["copy"]?.asString ?? "", text: text, context: arguments.context,
                             viewType: entry.viewType, profileStyle: true, detectLinks: true, onlyInApp: onlyInApp, openInfo: { [weak arguments] peerId, toChat, postId, action in
                arguments?.openPeer(peerId, toChat: toChat, postId: postId, action: action)
            }, hashtag: { [weak arguments] hashtag in
                arguments?.context.bindings.globalSearch(hashtag, searchesHere ? arguments?.peerId : nil, nil)
            }, launchApp: launch, launchAppTitle: launchTitle(entry.placement.role), canTranslate: true)
        }
    }

    static func peerId<Context: AccountContextProtocol>(_ arguments: PeerInfoArguments<Context>, _ value: String) -> Self {
        Self([value]) { entry, size in
            TextAndLabelItem(size, stableId: entry.stableId.hashValue, label: entry.title, copyMenuText: entry.placement.role["copy"]?.asString ?? "", text: value,
                             context: arguments.context, viewType: entry.viewType, profileStyle: true, _copyToClipboard: { arguments.copy(value) })
        }
    }

    static func media<Context: AccountContextProtocol>(_ arguments: PeerInfoArguments<Context>, _ tabs: PeerMediaTabsData, visible: Bool, bot: Bool = false) -> Self? {
        guard let controller = arguments.mediaController().map(PeerMediaControllerHandle.init) else { return nil }
        let directory = tabs.counts.map { PeerInfoStructure.record("mediaDirectory", peerMediaDirectoryFacts(tabs.collections, counts: $0, visible: visible, bot: bot)) }
        return Self([visible, directory, tabs.previews]) { [weak arguments] entry, size in
            let item = PeerMediaBlockRowItem(size, stableId: entry.stableId.hashValue, controller: controller.controller, isVisible: visible, viewType: entry.viewType)
            item.directory = directory
            item.previews = tabs.previews
            item.openDirectory = { [weak arguments, weak item] id in
                guard let arguments, let profile = item?.controller as? PeerMediaLoomProfileBlock<Context>,
                      let raw = Int32(exactly: id) else { return }
                profile.library.openDirectory(raw) { page in
                    if arguments.sidebar, let pane = arguments.getController?()?.page?.navigationController {
                        page.set("sidePanel", .bool(true))
                        pane.push(page)
                    } else { arguments.pushViewController(page) }
                }
            }
            return item
        }
    }

    private static func shared<Context: AccountContextProtocol>(_ key: String, _ role: LoomRecord, _ arguments: PeerInfoArguments<Context>) -> Self? {
        if key == "gap" { return .gap(role["height"]?.asInt.map { CGFloat($0) } ?? PeerInfoView<Context>.profileSectionSpacing) }
        if key == "scam" || key == "fake" {
            return Self { entry, size in
                TextAndLabelItem(size, stableId: entry.stableId.hashValue, label: entry.title, copyMenuText: role["copy"]?.asString ?? "",
                                 text: role["text"]?.asString ?? "", context: arguments.context, viewType: entry.viewType, profileStyle: true)
            }
        }
        guard let kind = role["footer"]?.asString.flatMap(PeerInfoEditFooterItem.Kind.init) else { return nil }
        let link: ((String) -> Void)? = switch kind {
        case .botFooter: { _ in (arguments as? UserInfoArguments<Context>)?.openBotfather() }
        case .notesFooter: { _ in }
        default: nil
        }
        return Self { PeerInfoEditFooterItem($1, stableId: $0.stableId.hashValue, kind: kind, text: $0.title, viewType: $0.viewType, linkAction: link) }
    }

    private static func card<Context: AccountContextProtocol>(_ id: Int, _ rows: [PeerInfoEntry], isCard: Bool, _ arguments: PeerInfoArguments<Context>) -> Self {
        Self([id, isCard, rows], id: isCard ? rows[0].stableId : AnyHashable(50_000 + id)) { [arguments] entry, size in
            var actionIds: [Int] = []
            let built = rows.compactMap { row -> PeerInfoRowItem? in
                guard let item = row.row(size) else { return nil }
                if isCard { actionIds.append((row.stableId.base as? Int) ?? row.stableId.hashValue) }
                if let text = item as? TextAndLabelItem, arguments.isTextRowExpanded(text.stableId) { text.expanded = true }
                return item
            }
            guard (arguments.context as? LoomUIContextProviding)?.loomUI != nil else {
                NSLog("PeerInfoEntry: missing Loom environment for peer.info.rows")
                return PeerInfoRowItem(size, height: 0, stableId: entry.stableId.hashValue)
            }
            return PeerInfoLoomRowsItem(size, stableId: entry.stableId.hashValue, context: arguments.context, rows: built, legacyActionIds: actionIds,
                                        onExpand: { [weak arguments] id in arguments?.expandTextRow(id) })
        }
    }

    static func entries<Context: AccountContextProtocol>(_ plan: LoomRecord, _ arguments: PeerInfoArguments<Context>, noteEntities: [MessageTextEntity] = [],
                                                         content: (String, LoomRecord) -> Self?) -> [PeerInfoEntry] {
        let roles = PeerInfoHeaderInk.record(plan["roles"]), inputs = PeerInfoHeaderInk.record(plan["inputs"])
        return (plan["blocks"]?.asList ?? []).flatMap { value -> [PeerInfoEntry] in
            guard case let .record(block) = value else { return [] }
            let rows = (block["rows"]?.asList ?? []).compactMap { cell -> PeerInfoEntry? in
                guard case let .record(data) = cell, let key = data["key"]?.asString, case let own = PeerInfoHeaderInk.record(data["role"]).merging(PeerInfoHeaderInk.record(roles[key])),
                      let section = data["section"]?.asInt, let id = data["id"]?.asInt, let order = data["order"]?.asInt,
                      let position = data["position"]?.asString.flatMap({ PeerInfoViewType.positions[$0] }) else { return nil }
                let action = data["action"]?.asString.flatMap(PeerInfoEditActionKind.init(rawValue:))
                let input: LoomRecord? = if case let .record(value)? = inputs[key] { value } else { nil }
                guard let content = input?["text"] != nil ? PeerInfoEditBlock.input(arguments) : shared(key, own, arguments) ?? content(key, own) else { return nil }
                var role = own
                if action == .row { role["editor"] = .string(key) }
                if let height = data["editorHeight"] { role["height"] = height }
                return PeerInfoEntry(placement: PeerInfoPlacement(section: section, position: position, id: id, order: order, action: action, key: key, role: role, input: input,
                                                                  noteEntities: input?["id"] == .string("note") ? noteEntities : []), content: content)
            }
            guard let id = block["id"]?.asInt, !rows.isEmpty else { return rows }
            return [PeerInfoEntry(rows: rows, content: card(id, rows, isCard: block["card"] == .bool(true), arguments))]
        }
    }
}

func peerInfoProfileUsernames(_ peer: EngineRawPeer) -> [String] {
    let active = peer.usernames.filter(\.isActive).map(\.username)
    guard active.isEmpty, let address = peer.addressName else { return active }
    return [address]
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
    ]), document: "peer.info.header-policy", environment: LoomStrings.shared).asString ?? ""
}
