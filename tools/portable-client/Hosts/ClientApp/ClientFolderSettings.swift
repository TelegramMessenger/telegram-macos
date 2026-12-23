import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientFolderSettings {
    private struct Facts {
        var isPremium = false
        var plain = EngineConfiguration.UserLimits.defaultValue
        var premium = EngineConfiguration.UserLimits.defaultValue

        var chats: Int { Int((isPremium ? premium : plain).maxFolderChatsCount) }
        var folders: Int { Int((isPremium ? premium : plain).maxFoldersCount) }
    }

    static let list = "settings.folders"
    static let editor = "settings.folders.folder"
    static let icons = "settings.folders.icon"
    private static let kinds: Set<String> = ["contacts", "bots", "groups", "channels"]

    weak var pages: ClientPages?
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let categories: [(category: ChatListFilterPeerCategories, peer: TelegramUser)]
    private let backend: LoomAppDataAccountBackend
    private let facts = Promise<Facts>()
    private let watching = MetaDisposable()
    private let choosing = MetaDisposable()
    private var known = Facts()
    private var opened: (filter: ChatListFilter, isNew: Bool)?

    init(_ account: Account, engine: TelegramEngine, labels: ClientLabels, avatars: ClientAvatars, store: @escaping (TelegramEngine, ChatListFilter) -> Signal<Never, RequestUpdateChatListFilterError>) {
        (self.account, self.engine, self.labels, self.avatars) = (account, engine, labels, avatars)
        let named: [(ChatListFilterPeerCategories, String)] = [(.contacts, "Contacts"), (.nonContacts, "NonContacts"), (.groups, "Groups"), (.channels, "Channels"), (.bots, "Bots"),
                                                               (.init(rawValue: 1 << 7), "MutedChats"), (.init(rawValue: 1 << 6), "ReadChats"), (.init(rawValue: 1 << 8), "Archive")]
        categories = named.map { ($0, Self.stand($0, labels.text("ChatList.Filter." + $1))) }
        var host: () -> LoomAppDataAccountHooks.FoldersHost? = { nil }
        backend = LoomAppDataAccountBackend(engine, LoomAppDataAccountHooks(foldersHost: { host() }, storeFolder: store))
        host = { [weak self] in self?.host() }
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

    func startList(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void { backend.startFoldersList(call, emit) }

    func startEditor(_ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { backend.startFolderEditor(call, emit) }

    func save(_ call: LoomCall) { backend.saveFolderEditor(call) }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) -> Bool {
        guard ["folders.", "folderEditor."].contains(where: request.operation.rawValue.hasPrefix) else { return false }
        switch request.fields {
        case .foldersSetSidebar(on: true), .folderEditorCreateInviteLink, .folderEditorOpenInviteLink: pages?.unavailable()
        default: backend.performFoldersAction(request, call)
        }
        return true
    }

    func menu(_ filter: ChatListFilter) {
        func item(_ id: String, _ title: String, _ icon: String, _ destructive: Bool = false) -> Value {
            ["id": .string(id), "title": .string(labels.text(title)), "icon": .string(icon), "destructive": .bool(destructive)]
        }
        guard case .filter = filter else {
            pages?.choose([item("list", "ChatList.Filter.EditFilters", "menu_edit")]) { [weak self] _ in self?.pages?.section(screen: Self.list) }
            return
        }
        pages?.choose([item("edit", "ChatList.Filter.Edit", "menu_edit"), item("addChats", "ChatList.Filter.AddChats", "menu_plus"), ["separator": true], item("delete", "ChatList.Filter.Delete", "menu_delete", true)]) { [weak self] in
            if $0 == "edit" { self?.pages?.clear() }
            self?.act($0.asString ?? "", filter)
        }
    }

    private func act(_ action: String, _ filter: ChatListFilter) {
        guard case let .filter(_, _, _, data) = filter else { return }
        switch action {
        case "edit": open(filter, isNew: false)
        case "addChats": addChats(filter, data)
        case "delete" where data.isShared: leave(filter)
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

    private func leave(_ filter: ChatListFilter) {
        guard case let .filter(id, title, _, data) = filter else { return }
        let joined = engine.peers.requestLeaveChatFolderSuggestions(folderId: id) |> timeout(5, queue: .mainQueue(), alternate: .single([]))
        choosing.set((joined |> take(1) |> deliverOnMainQueue).start(next: { [weak self] joined in
            guard let self else { return }
            let leave: ([PeerId]) -> Void = { [engine] in let _ = engine.peers.leaveChatFolder(folderId: id, removePeerIds: $0).start() }
            guard !joined.isEmpty else {
                let key = data.hasSharedLinks ? "SharedFolder.Confirm.Delete" : "ChatList.Filter.Confirm.Remove.Header", text = data.hasSharedLinks ? "SharedFolder.Confirm.Delete.Text" : "ChatList.Filter.Confirm.Remove.Text"
                pages?.ask(ClientDialog(title: labels.text(key), text: labels.text(text), ok: labels.text("ChatList.Filter.Confirm.Remove.OK"), destructive: true)) { if $0 == "ok" { leave([]) } }
                return
            }
            let text = labels.text("SharedFolder.Status.Remove", title.text).replacingOccurrences(of: "**", with: "")
            pages?.ask(ClientDialog(title: labels.text("SharedFolder.Title.RemoveFolder"), text: text, ok: labels.text("SharedFolder.Done.RemoveFolderAndChats"), cancel: labels.text("Alert.Cancel"),
                                    third: labels.text("SharedFolder.Done.RemoveFolder"), destructive: true)) { if $0 == "ok" { leave(joined) } else if $0 == "third" { leave([]) } }
        }))
    }

    private func select(_ selected: Set<PeerId>, _ offered: [Peer], _ limit: Int, _ include: Bool, _ done: @escaping ([PeerId]) -> Void) {
        let ids = selected.filter { category($0) == nil }, chosen = Set(selected.subtracting(ids).map { String($0.toInt64()) })
        let choices = offered.map { ClientPicker.Choice(id: String($0.id.toInt64()), title: labels.person($0), avatar: avatars.name($0)) }
        choosing.set((account.postbox.transaction { transaction in ids.compactMap(transaction.getPeer) } |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            let missing = ids.subtracting(peers.map(\.id)), named = peers.map { ($0, self.labels.title($0)) }.sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }.map(\.0)
            let request = ClientPicker.Request(title: labels.text(include ? "ChatList.Filter.Include.AddChat" : "ChatList.Filter.Exclude.AddChat"), kinds: Self.kinds, isMultiple: true, offersOwn: true, choices: choices, chosen: chosen, selected: named, limit: limit,
                                               limitText: labels.text(include ? "ChatList.Filter.Include.LimitReached.New" : "ChatList.Filter.Exclude.LimitReached.New", limit))
            pages?.pick(request) { keys, _ in done(keys.compactMap(LoomAppDataRecords.peerId) + missing) }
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
            showLimit: { [weak self] _, _ in
                guard let self else { return }
                pages?.ask(ClientDialog(text: labels.text("Premium.Limit.Locked.Folders.Info", String(self.known.folders)).replacingOccurrences(of: "**", with: ""), single: true))
            },
            showTagsPremium: { [weak self] _ in self?.pages?.unavailable() },
            deleteShared: { [weak self] filter, _ in self?.leave(filter) },
            showInactiveChannels: { _ in },
            peerCanBeShared: { _, _ in false },
            openPeerInfo: { [weak self] id, _ in if self?.category(id) == nil { self?.pages?.profile(id) } },
            openSharedLink: { [weak self] _, _, _, _ in self?.pages?.unavailable() },
            pickIcon: { [weak self] _, _, done in self?.pickIcon(done) },
            selectPeers: { [weak self] selected, offered, limit, include, _, done in self?.select(selected, offered, limit, include, done) },
            initialEditor: { [weak self] _ in self?.opened },
            sidebarEntry: { _, _ in nil },
            sidebarSelect: { _, _, _ in },
            sidebarEdit: { _ in }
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
