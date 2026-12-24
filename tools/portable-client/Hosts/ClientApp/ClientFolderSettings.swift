import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientFolderSettings {
    struct Facts {
        var isPremium = false
        var plain = EngineConfiguration.UserLimits.defaultValue
        var premium = EngineConfiguration.UserLimits.defaultValue

        var chats: Int { Int((isPremium ? premium : plain).maxFolderChatsCount) }
        var folders: Int { Int((isPremium ? premium : plain).maxFoldersCount) }
        var sharedFolders: Int { Int((isPremium ? premium : plain).maxSharedFolderJoin) }
        var invites: Int { Int((isPremium ? premium : plain).maxSharedFolderInviteLinks) }
        var channels: Int { Int((isPremium ? premium : plain).maxChannelsCount) }
    }

    static let list = "settings.folders"
    static let editor = "settings.folders.folder"
    static let icons = "settings.folders.icon"
    private static let kinds: Set<String> = ["contacts", "bots", "groups", "channels"]

    weak var bar: ClientFolders?
    weak var pages: ClientPages? {
        didSet {
            sharing.pages = pages
            LoomAppDataAccountHooks.unset = { [weak pages] name, call in
                Log.note("no host: \(name)")
                pages?.unavailable()
                call?.fail("unavailable")
            }
        }
    }
    let sharing: ClientFolderSharing
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let categories: [(category: ChatListFilterPeerCategories, peer: TelegramUser)]
    let backend: LoomAppDataAccountBackend
    private let facts = Promise<Facts>()
    private let watching = MetaDisposable()
    private let choosing = MetaDisposable()
    private(set) var known = Facts()
    private var opened: (filter: ChatListFilter, isNew: Bool)?

    init(_ account: Account, engine: TelegramEngine, labels: ClientLabels, avatars: ClientAvatars, manager: AccountManager<TelegramAccountManagerTypes>? = nil, context: ClientContext? = nil, requests: any ClientFolderRequests, store: @escaping (TelegramEngine, ChatListFilter) -> Signal<Never, RequestUpdateChatListFilterError>) {
        (self.account, self.engine, self.labels, self.avatars) = (account, engine, labels, avatars)
        let named: [(ChatListFilterPeerCategories, String)] = [(.contacts, "Contacts"), (.nonContacts, "NonContacts"), (.groups, "Groups"), (.channels, "Channels"), (.bots, "Bots"),
                                                               (.init(rawValue: 1 << 7), "MutedChats"), (.init(rawValue: 1 << 6), "ReadChats"), (.init(rawValue: 1 << 8), "Archive")]
        categories = named.map { ($0, Self.stand($0, labels.text("ChatList.Filter." + $1))) }
        var host: () -> LoomAppDataAccountHooks.FoldersHost? = { nil }, limits: () -> Facts = { Facts() }
        var hooks = LoomAppDataAccountHooks(avatars, sharing: requests)
        (hooks.foldersHost, hooks.storeFolder, hooks.accountManager) = ({ host() }, store, manager)
        hooks.languageCatalog = { SystemLanguage.catalog(manager) }
        hooks.context = context
        hooks.profile = (observe: { _, _, _ in {} }, perform: { _, _ in }, birthday: { (true, ClientEditing.birthday($1)) })
        hooks.sessionEnvironment = { .single(LoomSessionEnvironment(renamed: nil, custom: nil, limit: 32, monochrome: false, language: SystemLanguage.current.identifier)) }
        backend = LoomAppDataAccountBackend(engine: engine, hooks: hooks)
        sharing = ClientFolderSharing(engine, requests: requests, labels: labels, avatars: avatars) { limits() }
        host = { [weak self] in self?.host() }
        limits = { [weak self] in self?.known ?? Facts() }
        let data = engine.data
        facts.set(combineLatest(data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)), data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false)),
                                data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true))) |> map { Facts(isPremium: $0?.isPremium == true, plain: $1, premium: $2) })
        watching.set((facts.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.known = $0 }))
    }

    deinit {
        watching.dispose()
        choosing.dispose()
    }

    var limits: Signal<Value, NoError> {
        facts.get() |> map { ["premium": .bool($0.isPremium), "current": ["folders": .int($0.folders)], "max": ["folders": .int(Int($0.premium.maxFoldersCount))]] }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) -> Bool {
        guard ["folders.", "foldersSidebar.", "folderEditor."].contains(where: request.operation.rawValue.hasPrefix) else { return false }
        if case let .foldersSidebarMove(from, to) = request.fields {
            bar?.move(from, to)
        } else {
            backend.perform(request, call)
        }
        return true
    }

    func menu(_ filter: ChatListFilter) {
        func item(_ id: String, _ title: String, _ icon: String, _ destructive: Bool = false) -> Value {
            ["id": .string(id), "title": .string(labels.text(title)), "icon": .string(icon), "destructive": .bool(destructive)]
        }
        guard case let .filter(_, _, _, data) = filter else {
            pages?.choose([item("list", "ChatList.Filter.EditFilters", "menu_edit")]) { [weak self] _ in self?.pages?.section(screen: Self.list) }
            return
        }
        pages?.choose([item("edit", "ChatList.Filter.Edit", "menu_edit"), item("addChats", "ChatList.Filter.AddChats", "menu_plus")] + (data.isShared ? [item("share", "ChatList.Filter.Share", "menu_share")] : []) + [["separator": true], item("delete", "ChatList.Filter.Delete", "menu_delete", true)]) { [weak self] in
            if $0 == "edit" { self?.pages?.clear() }
            self?.act($0.asString ?? "", filter)
        }
    }

    private func act(_ action: String, _ filter: ChatListFilter) {
        if action == "editFolders" { pages?.section(screen: Self.list); return }
        guard case let .filter(_, _, _, data) = filter else { return }
        switch action {
        case "edit": open(filter, isNew: false)
        case "addChats": addChats(filter, data)
        case "share": sharing.share(filter)
        case "delete" where data.isShared: sharing.leave(filter)
        case "delete":
            pages?.ask(ClientDialog(title: labels.text("ChatList.Filter.Confirm.Remove.Header"), text: labels.text("ChatList.Filter.Confirm.Remove.Text"), ok: labels.text("ChatList.Filter.Confirm.Remove.OK"), destructive: true)) { [engine] in
                if $0 == "ok" { let _ = engine.peers.updateChatListFiltersInteractively { $0.filter { $0.id != filter.id } }.start() }
            }
        default: pages?.unavailable()
        }
    }

    private func open(_ filter: ChatListFilter, isNew: Bool) {
        opened = (filter, isNew)
        pages?.openFolder(title: isNew ? "ChatList.Filter.NewTitle" : "ChatList.Filter.Title")
    }

    private func addChats(_ filter: ChatListFilter, _ data: ChatListFilterData) {
        let limit = known.chats
        select(Set(data.includePeers.peers), [], limit, true) { [engine] ids in
            let _ = engine.peers.updateChatListFiltersInteractively { $0.map { $0.id == filter.id ? Self.including(ids, in: $0, limit: limit) : $0 } }.start()
        }
    }

    static func including(_ ids: [PeerId], in filter: ChatListFilter, limit: Int) -> ChatListFilter {
        guard case .filter(let id, let title, let emoticon, var data) = filter else { return filter }
        let old = data.includePeers.peers.filter(ids.contains)
        data.includePeers.setPeers(Array((old + ids.filter { !old.contains($0) }).prefix(limit)))
        data.excludePeers.removeAll(where: data.includePeers.peers.contains)
        return .filter(id: id, title: title, emoticon: emoticon, data: data)
    }

    private func select(_ selected: Set<PeerId>, _ offered: [Peer], _ limit: Int, _ include: Bool, _ done: @escaping ([PeerId]) -> Void) {
        let ids = selected.filter { category($0) == nil }, chosen = Set(selected.subtracting(ids).map { String($0.toInt64()) })
        let choices = offered.map { ClientPicker.Choice(id: String($0.id.toInt64()), title: labels.person($0), avatar: avatars.name($0)) }
        choosing.set((account.postbox.transaction { transaction in ids.compactMap(transaction.getPeer) } |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            let missing = ids.subtracting(peers.map(\.id)), named = peers.map { ($0, self.labels.title($0)) }.sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }.map(\.0)
            let request = ClientPicker.Request(title: labels.text(include ? "ChatList.Filter.Include.AddChat" : "ChatList.Filter.Exclude.AddChat"), kinds: Self.kinds, isMultiple: true, offersOwn: true, choices: choices, chosen: chosen, selected: named, limit: limit,
                                               limitText: labels.text(include ? "ChatList.Filter.Include.LimitReached.New" : "ChatList.Filter.Exclude.LimitReached.New", limit))
            pages?.pick(request) { keys, _ in done(keys.compactMap { Int64($0).map(PeerId.init) } + missing) }
        }))
    }

    private func category(_ id: PeerId) -> ChatListFilterPeerCategories? { categories.first { $0.peer.id == id }?.category }

    private func defaultTitle(_ category: String, _ excludesRead: Bool, _ excludesMuted: Bool) -> String {
        let names = ["channels": "Channels", "groups": "Groups", "bots": "Bots", "contacts": "Contacts", "nonContacts": "NonContacts"]
        let name = category == "all" ? excludesRead ? "Unread" : excludesMuted ? "Unmuted" : nil : names[category]
        return name.map { labels.text("ChatList.Filter.Tilte.Default." + $0) } ?? ""
    }

    private func pickIcon(_ done: @escaping (String?) -> Void) {
        guard let pages, let screen = pages.make(Self.icons) else { return }
        pages.show(screen, title: labels.text("VoiceOver.Common.ChooseIcon"), size: CGSize(width: 220, height: 310)) { done($0.asString) }
    }

    private func host() -> LoomAppDataAccountHooks.FoldersHost {
        let known = known
        return (
            filterPredicates: { [account] _ in
                communityFilterCategories(account: account) |> map { categories in { $0.flatMap { chatListFilterPredicate(for: $0, communityCategories: categories) } } }
            },
            appearanceTick: { [facts] in facts.get() |> deliverOnMainQueue |> map { _ in } },
            isPremium: { [weak self] in self?.known.isPremium == true },
            limits: { [weak self] in
                let known = self?.known ?? known
                return (Int(known.plain.maxFolderChatsCount), Int(known.premium.maxFolderChatsCount), Int(known.plain.maxSharedFolderJoin), Int(known.premium.maxSharedFolderJoin), Int(known.plain.maxSharedFolderInviteLinks), Int(known.premium.maxSharedFolderInviteLinks))
            },
            iconInfo: { filter in
                var color = ""
                if case let .filter(_, _, _, data) = filter, let value = data.color { color = ClientAvatars.colors(Int(value.rawValue)).bottom }
                return ("theme:\(FolderIcon(filter).emoticon.iconName):grayIcon", 24, color)
            },
            swatches: { (0 ..< 7).map { ($0, ClientAvatars.colors($0).bottom) } },
            categoryPeer: { [categories] category in categories.first { $0.category == category }?.peer ?? Self.stand(category, "") },
            categoryForPeer: { [weak self] in self?.category($0) },
            defaultTitle: { [weak self] in self?.defaultTitle($0, $1, $2) ?? "" },
            openEditor: { [weak self] filter, isNew, _ in self?.open(filter, isNew: isNew) },
            menuAction: { [weak self] action, filter, _ in self?.act(action, filter) },
            showLimit: { [weak self] kind, _ in self?.sharing.limit(kind) },
            showTagsPremium: { [weak self] _ in self?.pages?.unavailable() },
            deleteShared: { [weak self] filter, _ in self?.sharing.leave(filter) },
            showInactiveChannels: { [weak self] _ in self?.sharing.limit("inactiveChannels") },
            peerCanBeShared: { peer, _ in ClientFolderSharing.isShareable(peer) },
            openPeerInfo: { [weak self] id, _ in if self?.category(id) == nil { self?.pages?.profile(id) } },
            openSharedLink: { [weak self] filter, link, _, updated in self?.sharing.open(filter, link, updated) },
            pickIcon: { [weak self] _, _, done in self?.pickIcon(done) },
            selectPeers: { [weak self] selected, offered, limit, include, _, done in self?.select(selected, offered, limit, include, done) },
            initialEditor: { [weak self] _ in self?.opened },
            sidebarEntry: { [weak self] _, id in self?.bar?.entry(id) },
            sidebarSelect: { [weak self] filter, _, _ in self?.bar?.open(filter.id) },
            sidebarEdit: { [weak self] _ in self?.pages?.section(screen: Self.list) }
        )
    }

    private static func stand(_ category: ChatListFilterPeerCategories, _ title: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(Int64(category.rawValue))), accessHash: nil, firstName: title, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [],
                     emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

extension ClientPages {
    func openFolder(title: String) {
        guard let screen = make(ClientFolderSettings.editor, extend: { [weak self] libraries in
            libraries.implementAction("ui.done") { _, call in self?.close(call.origin as? Screen) }
        }) else { return }
        push(ClientFolderSettings.editor, screen, title: title)
    }
}
