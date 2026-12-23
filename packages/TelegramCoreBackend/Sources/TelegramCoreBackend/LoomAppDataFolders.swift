import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountHooks {
    public typealias FoldersHost = (
        filterPredicates: (LoomCall) -> Signal<(ChatListFilter?) -> ChatListFilterPredicate?, NoError>?,
        appearanceTick: () -> Signal<Void, NoError>,
        isPremium: () -> Bool,
        limits: () -> (chatsDefault: Int, chatsPremium: Int, sharedDefault: Int, sharedPremium: Int, invitesDefault: Int, invitesPremium: Int),
        iconInfo: (ChatListFilter) -> (image: String, width: Int, tagColor: String),
        swatches: () -> [(Int, String)],
        categoryPeer: (ChatListFilterPeerCategories) -> Peer,
        categoryForPeer: (PeerId) -> ChatListFilterPeerCategories?,
        defaultTitle: (String, Bool, Bool) -> String,
        openEditor: (ChatListFilter, Bool, LoomCall) -> Void,
        menuAction: (String, ChatListFilter, LoomCall) -> Void,
        showLimit: (String, LoomCall) -> Void,
        showTagsPremium: (LoomCall) -> Void,
        deleteShared: (ChatListFilter, LoomCall) -> Void,
        showInactiveChannels: (LoomCall) -> Void,
        peerCanBeShared: (Peer, LoomCall) -> Bool,
        openPeerInfo: (PeerId, LoomCall) -> Void,
        openSharedLink: (ChatListFilter, ExportedChatFolderLink?, LoomCall, @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) -> Void,
        pickIcon: (String, LoomCall, @escaping (String?) -> Void) -> Void,
        selectPeers: (Set<PeerId>, [Peer], Int, Bool, LoomCall, @escaping ([PeerId]) -> Void) -> Void,
        initialEditor: (LoomCall) -> (filter: ChatListFilter, isNew: Bool)?,
        sidebarEntry: (LoomCall, Int32) -> (filter: ChatListFilter, selected: Bool)?,
        sidebarSelect: (ChatListFilter, Bool, LoomCall) -> Void,
        sidebarEdit: (LoomCall) -> Void
    )
}

private extension ChatListFilterPeerCategories {
    static let excludeReadFlag = Self(rawValue: 1 << 6)
    static let excludeMutedFlag = Self(rawValue: 1 << 7)
    static let excludeArchivedFlag = Self(rawValue: 1 << 8)
}

private extension ChatListFilter {
    var folderData: ChatListFilterData? { if case let .filter(_, _, _, data) = self { data } else { nil } }
    var isAllChatsFilter: Bool { if case .allChats = self { true } else { false } }
    var folderTitle: ChatFolderTitle? { if case let .filter(_, title, _, _) = self { title } else { nil } }
    var folderId: Int32 { if case let .filter(id, _, _, _) = self { id } else { -1 } }
    func replacingTitle(_ title: ChatFolderTitle) -> ChatListFilter {
        guard case let .filter(id, _, emoticon, data) = self else { return self }
        return .filter(id: id, title: title, emoticon: emoticon, data: data)
    }
    func replacingData(_ data: ChatListFilterData) -> ChatListFilter {
        guard case let .filter(id, title, emoticon, _) = self else { return self }
        return .filter(id: id, title: title, emoticon: emoticon, data: data)
    }
    func mutatingData(_ body: (inout ChatListFilterData) -> Void) -> ChatListFilter {
        guard var data = folderData else { return self }
        body(&data)
        return replacingData(data)
    }
}

final class LoomAppDataFoldersStore {
    var lists: [ObjectIdentifier: (filters: [ChatListFilter], featured: [ChatListFeaturedFilter])] = [:]
    var editors: [ObjectIdentifier: FolderEditorSession] = [:]
}

final class FolderEditorSession {
    private static let includeCategories: [ChatListFilterPeerCategories] = [.contacts, .nonContacts, .groups, .channels, .bots]
    private static let excludeCategories: [ChatListFilterPeerCategories] = [.excludeMutedFlag, .excludeReadFlag, .excludeArchivedFlag]
    private static let categoryNames: [ChatListFilterPeerCategories: String] = [
        .groups: "groups", .channels: "channels", .contacts: "contacts", .nonContacts: "nonContacts",
        .bots: "bots", .excludeMutedFlag: "excludeMuted", .excludeReadFlag: "excludeRead", .excludeArchivedFlag: "excludeArchived",
    ]
    private struct Draft: Equatable {
        var filter: ChatListFilter, initialFilter: ChatListFilter, isNew: Bool, changedName: Bool, nameAnimation: Bool
        var titleRevision = 0, creatingLink = false, inviteLinks: [ExportedChatFolderLink]?, linkSaving: String? = nil
        var savedFilter: ChatListFilter? { isNew ? nil : initialFilter }
    }

    private let engine: TelegramEngine, hooks: LoomAppDataAccountHooks, host: LoomAppDataAccountHooks.FoldersHost
    private let statePromise: ValuePromise<Draft>, stateValue: Atomic<Draft>
    private let actionsDisposable = DisposableSet()
    private var linksStarted = false, currentVisibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false, isVisible: { _ in true })

    init(engine: TelegramEngine, hooks: LoomAppDataAccountHooks, host: LoomAppDataAccountHooks.FoldersHost, filter: ChatListFilter, isNew: Bool) {
        (self.engine, self.hooks, self.host) = (engine, hooks, host)
        var initial = Draft(filter: filter, initialFilter: filter, isNew: isNew, changedName: !isNew, nameAnimation: isNew || (filter.folderTitle?.enableAnimations ?? false), inviteLinks: isNew ? [] : nil)
        Self.applyDefaultTitleIfNeeded(&initial, defaultTitle: host.defaultTitle)
        self.statePromise = ValuePromise(initial, ignoreRepeated: true)
        self.stateValue = Atomic(value: initial)
    }
    deinit { actionsDisposable.dispose() }

    private var maxPeers: Int { let l = host.limits(); return host.isPremium() ? l.chatsPremium : l.chatsDefault }
    private static func contains(_ category: ChatListFilterPeerCategories, in data: ChatListFilterData?) -> Bool {
        guard let data else { return false }
        switch category {
        case .excludeMutedFlag: return data.excludeMuted
        case .excludeReadFlag: return data.excludeRead
        case .excludeArchivedFlag: return data.excludeArchived
        default: return data.categories.contains(category)
        }
    }
    private func updateDraft(_ body: (inout Draft) -> Void) {
        statePromise.set(stateValue.modify { var d = $0; body(&d); return d })
    }
    private func storedPeers(_ ids: [PeerId]) -> Signal<[Peer], NoError> {
        guard !ids.isEmpty else { return .single([]) }
        return engine.data.get(EngineDataList(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map { $0.compactMap { $0?._asPeer() } }
    }
    private static func applyDefaultTitleIfNeeded(_ draft: inout Draft, defaultTitle: (String, Bool, Bool) -> String) {
        guard !draft.changedName, let data = draft.filter.folderData, data.includePeers.peers.isEmpty else { return }
        let category = data.categories == .all ? "all" : categoryNames[data.categories] ?? ""
        let name = defaultTitle(category, data.excludeRead, data.excludeMuted)
        guard !name.isEmpty else { return }
        let updated = draft.filter.replacingTitle(.init(text: name, entities: [], enableAnimations: draft.nameAnimation))
        if updated != draft.filter { draft.filter = updated; draft.titleRevision += 1 }
    }
    func start(_ emit: @escaping (LoomAppDataUpdate) -> Void) -> Disposable {
        if !linksStarted {
            linksStarted = true
            let draft = stateValue.with { $0 }
            if !draft.isNew {
                let signal = engine.peers.getExportedChatFolderLinks(id: draft.filter.folderId) |> map { $0 ?? [] } |> deliverOnMainQueue
                actionsDisposable.add(signal.start(next: { [weak self] links in self?.updateDraft { $0.inviteLinks = links } }))
            }
        }
        let signal = combineLatest(host.appearanceTick(), statePromise.get(), hooks.visibility)
        |> mapToSignal { [weak self] _, draft, visibility -> Signal<(Draft, LoomTelegramReadVisibility, [Peer], [Peer]), NoError> in
            guard let self, let data = draft.filter.folderData else { return .single((draft, visibility, [], [])) }
            let included = data.includePeers.peers.filter(visibility.isVisible)
            let excluded = data.excludePeers.filter(visibility.isVisible)
            return combineLatest(self.storedPeers(included), self.storedPeers(excluded)) |> map { (draft, visibility, $0, $1) }
        } |> deliverOnMainQueue
        return signal.start(next: { [weak self] draft, visibility, includePeers, excludePeers in
            guard let self else { return }
            self.currentVisibility = visibility
            emit(self.buildUpdate(draft: draft, visibility: visibility, includePeers: includePeers, excludePeers: excludePeers))
        })
    }

    private func buildUpdate(draft: Draft, visibility: LoomTelegramReadVisibility, includePeers: [Peer], excludePeers: [Peer]) -> LoomAppDataUpdate {
        let data = draft.filter.folderData
        var allPeers: [Peer] = []
        var categoryPeers: [String: Value] = [:]
        for (category, name) in Self.categoryNames where Self.contains(category, in: data) {
            let peer = host.categoryPeer(category)
            allPeers.append(peer)
            categoryPeers[name] = .record(["id": .peerKey(peer.id), "categoryName": .string(name)])
        }
        allPeers.append(contentsOf: includePeers)
        allPeers.append(contentsOf: excludePeers)
        func peerValue(_ peer: Peer) -> Value {
            if let cat = host.categoryForPeer(peer.id), let name = Self.categoryNames[cat] {
                return .record(["id": .peerKey(peer.id), "categoryName": .string(name)])
            }
            return .record(["id": .peerKey(peer.id), "title": .string(loomPeerDisplayName(peer))])
        }
        let limits = host.limits(), title = draft.filter.folderTitle
        let swatches = host.swatches().map { Value.record(["index": .int($0.0), "hex": .string($0.1)]) }
        let links: Value = draft.inviteLinks.map { list in
            .list(list.map { link in
                .record(["url": .string(link.link), "title": .string(link.title), "chatCount": .int(link.peerIds.filter(visibility.allowsActivity).count), "revoked": .bool(link.isRevoked)])
            })
        } ?? .null
        let record: LoomRecord = [
            "ready": true, "isNew": .bool(draft.isNew), "changed": .bool(draft.filter != draft.initialFilter),
            "isPremium": .bool(host.isPremium()), "isShared": .bool(data?.isShared ?? false), "isAllChats": .bool(draft.filter.isAllChatsFilter),
            "nameAnimation": .bool(draft.nameAnimation), "creatingLink": .bool(draft.creatingLink),
            "categoryMask": .int(Int(data?.categories.rawValue ?? 0)), "allCategoryMask": .int(Int(ChatListFilterPeerCategories.all.rawValue)),
            "includePeerCount": .int(data?.includePeers.peers.count ?? 0), "defaultLimit": .int(limits.chatsDefault),
            "premiumLimit": .int(limits.chatsPremium), "titleRevision": .int(draft.titleRevision),
            "categoryPeers": .record(categoryPeers), "excludePeerIds": .list((data?.excludePeers ?? []).map { .peerKey($0) }),
            "title": title.map { .string($0.text) } ?? .null, "titleEntities": hooks.entityRecords(title?.entities ?? [], [:]),
            "linkSaving": draft.linkSaving.map(Value.string) ?? .null, "icon": .string(host.iconInfo(draft.filter).image),
            "includePeers": .list(includePeers.map(peerValue)), "excludePeers": .list(excludePeers.map(peerValue)),
            "color": data?.color.map { .int(Int($0.rawValue)) } ?? .null, "colors": .list(swatches), "inviteLinks": links,
        ]
        return LoomAppDataUpdate(.record(record), native: allPeers)
    }

    func setTitle(_ text: String, entities: Value) {
        let parsed = hooks.textEntities(text, entities)
        updateDraft { $0.changedName = true; $0.filter = $0.filter.replacingTitle(.init(text: text, entities: parsed, enableAnimations: $0.nameAnimation)) }
    }
    func toggleNameAnimation() {
        updateDraft {
            $0.nameAnimation.toggle()
            let t = $0.filter.folderTitle
            $0.filter = $0.filter.replacingTitle(.init(text: t?.text ?? "", entities: t?.entities ?? [], enableAnimations: $0.nameAnimation))
        }
    }
    func updateEmoticon(_ emoji: String?) {
        updateDraft { if case let .filter(id, title, _, data) = $0.filter { $0.filter = .filter(id: id, title: title, emoticon: emoji, data: data) } }
    }
    func setColor(_ color: Int32?) { updateDraft { $0.filter = $0.filter.mutatingData { $0.color = color.flatMap(PeerNameColor.init(rawValue:)) } } }
    func editPeers(include: Bool, call: LoomCall) {
        let maximumPeers = maxPeers, visibility = currentVisibility
        guard let data = stateValue.with({ $0.filter.folderData }) else { return }
        let categories = include ? Self.includeCategories : Self.excludeCategories
        let currentPeers = include ? data.includePeers.peers : data.excludePeers
        let selectedCategories = categories.filter { Self.contains($0, in: data) }.map(host.categoryPeer)
        let additionItems: [Peer] = (include && data.isShared) ? [] : categories.map(host.categoryPeer)
        host.selectPeers(Set(currentPeers.filter(visibility.allowsActivity) + selectedCategories.map(\.id)), additionItems, maximumPeers, include, call) { [weak self] peerIds in
            guard let self else { return }
            self.updateDraft { draft in
                let keep: (PeerId) -> Bool = { !self.currentVisibility.isVisible($0) }
                let cats = peerIds.compactMap(self.host.categoryForPeer), peers = peerIds.filter { self.host.categoryForPeer($0) == nil }
                func merged(_ list: [PeerId], existing: [PeerId]) -> [PeerId] {
                    let chosen = Set(list)
                    var seen = Set<PeerId>(), out: [PeerId] = []
                    for id in list + existing.filter({ keep($0) && !chosen.contains($0) }) where seen.insert(id).inserted { out.append(id) }
                    return Array(out.prefix(maximumPeers))
                }
                draft.filter = draft.filter.mutatingData { data in
                    if include {
                        data.includePeers.setPeers(merged(peers, existing: data.includePeers.peers))
                        data.excludePeers.removeAll(where: data.includePeers.peers.contains)
                        data.categories = cats.reduce(into: []) { $0.insert($1) }
                    } else {
                        data.excludePeers = merged(peers, existing: data.excludePeers)
                        data.includePeers.setPeers(data.includePeers.peers.filter { !data.excludePeers.contains($0) })
                        data.excludeMuted = cats.contains(.excludeMutedFlag)
                        data.excludeRead = cats.contains(.excludeReadFlag)
                        data.excludeArchived = cats.contains(.excludeArchivedFlag)
                    }
                }
                Self.applyDefaultTitleIfNeeded(&draft, defaultTitle: self.host.defaultTitle)
            }
        }
    }
    func removePeer(_ peerId: PeerId, include: Bool) {
        updateDraft { draft in
            draft.filter = draft.filter.mutatingData { data in
                let cat = self.host.categoryForPeer(peerId)
                if include {
                    data.includePeers.setPeers(data.includePeers.peers.filter { $0 != peerId })
                    if let cat { data.categories.remove(cat) }
                } else {
                    data.excludePeers.removeAll { $0 == peerId }
                    if cat == .excludeMutedFlag { data.excludeMuted = false }
                    if cat == .excludeReadFlag { data.excludeRead = false }
                    if cat == .excludeArchivedFlag { data.excludeArchived = false }
                }
            }
            Self.applyDefaultTitleIfNeeded(&draft, defaultTitle: self.host.defaultTitle)
        }
    }
    static func storing(_ filter: ChatListFilter, replacing saved: ChatListFilter?, in filters: [ChatListFilter]) -> [ChatListFilter] {
        guard filter != saved else { return filters }
        var filters = filters
        if let index = filters.firstIndex(where: { $0.folderId == filter.folderId }) { filters[index] = filter } else { filters.append(filter) }
        return filters
    }
    private func saveLocal(_ filter: ChatListFilter, replacing saved: ChatListFilter? = nil, savedOnServer: Bool) {
        _ = engine.peers.updateChatListFiltersInteractively { Self.storing(filter, replacing: saved, in: $0) }.start()
        if savedOnServer { updateDraft { $0.isNew = false } }
    }
    private func replaceLink(_ link: ExportedChatFolderLink, with updated: ExportedChatFolderLink?) {
        updateDraft { draft in
            draft.creatingLink = false
            if let index = draft.inviteLinks?.firstIndex(where: { $0.link == link.link }) {
                draft.inviteLinks?.remove(at: index)
                if let updated { draft.inviteLinks?.insert(updated, at: index) }
            }
        }
    }
    private func syncBeforeLink(_ snapshot: Draft, applyOnSync: @escaping (inout Draft) -> Void = { _ in }, onError: @escaping () -> Void, completed: @escaping () -> Void) {
        let filter = snapshot.filter
        let signal: Signal<Never, RequestUpdateChatListFilterError> = snapshot.initialFilter == filter ? .complete() : (engine.peers.requestUpdateChatListFilter(id: filter.folderId, filter: filter) |> deliverOnMainQueue)
        actionsDisposable.add(signal.start(error: { _ in onError() }, completed: { [weak self] in
            guard let self else { return }
            self.updateDraft { draft in applyOnSync(&draft); draft.initialFilter = filter }
            self.saveLocal(filter, replacing: snapshot.savedFilter, savedOnServer: true)
            completed()
        }))
    }
    func createInviteLink(call: LoomCall, onError: @escaping (String) -> Void) {
        let snapshot = stateValue.with { $0 }
        guard let data = snapshot.filter.folderData, !snapshot.creatingLink else { return }
        updateDraft { $0.creatingLink = true }
        let filter = snapshot.filter
        syncBeforeLink(snapshot, onError: { [weak self] in self?.updateDraft { $0.creatingLink = false }; onError("generic") }) { [weak self] in
            guard let self else { return }
            let l = self.host.limits(), isPremium = self.host.isPremium()
            let fLimit = isPremium ? l.sharedPremium : l.sharedDefault, iLimit = isPremium ? l.invitesPremium : l.invitesDefault
            let currentLinks = self.stateValue.with { $0.inviteLinks }
            let limitsSig = chatListFilterPreferences(engine: self.engine) |> take(1) |> map { prefs -> (Bool, Bool) in
                let sharedCount = (filter.folderData?.isShared == true && filter.folderData?.hasSharedLinks == true) ? 0 : prefs.list.filter { $0.folderData?.isShared == true }.count
                let limitF = sharedCount >= fLimit, limitI = (!isPremium || !limitF) && ((currentLinks?.count ?? 0) >= iLimit)
                return (limitF, limitI)
            }
            let canCreate = self.storedPeers(data.includePeers.peers) |> map { [host = self.host] peers in peers.contains { host.peerCanBeShared($0, call) } }
            self.actionsDisposable.add((combineLatest(limitsSig, canCreate) |> deliverOnMainQueue).start(next: { [weak self] limits, canCreateLink in
                self?.exportInviteLink(filter: filter, data: data, limitFilters: limits.0, limitInvites: limits.1, canCreateLink: canCreateLink, call: call, onError: onError)
            }))
        }
    }
    private func exportInviteLink(filter: ChatListFilter, data: ChatListFilterData, limitFilters: Bool, limitInvites: Bool, canCreateLink: Bool, call: LoomCall, onError: @escaping (String) -> Void) {
        let updateLink: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void = { [weak self] in self?.replaceLink($0, with: $1) }
        guard canCreateLink else { updateDraft { $0.creatingLink = false }; host.openSharedLink(filter, nil, call, updateLink); return }
        if limitFilters || limitInvites { host.showLimit(limitFilters ? "sharedFolders" : "sharedInvites", call); updateDraft { $0.creatingLink = false }; return }
        let makeUrl = engine.peers.exportChatFolder(filterId: filter.folderId, title: "", peerIds: data.includePeers.peers) |> deliverOnMainQueue
        actionsDisposable.add(makeUrl.start(next: { [weak self] link in
            guard let self else { return }
            self.updateDraft { draft in
                draft.creatingLink = false; draft.inviteLinks?.append(link)
                var updatedData = data; updatedData.isShared = true
                for peerId in link.peerIds.reversed() { _ = updatedData.includePeers.addPeer(peerId) }
                let updated = draft.filter.replacingData(updatedData)
                draft.filter = updated; draft.initialFilter = updated
            }
            let saved = self.stateValue.with { $0.filter }
            self.saveLocal(saved, savedOnServer: false)
            self.host.openSharedLink(saved, link, call, updateLink)
        }, error: { [weak self] error in
            guard let self else { return }
            self.updateDraft { $0.creatingLink = false }
            switch error {
            case .limitExceeded: self.host.showLimit("sharedInvites", call)
            case .sharedFolderLimitExceeded: self.host.showLimit("sharedFolders", call)
            case .tooManyChannels: self.host.showInactiveChannels(call)
            case .tooManyChannelsInAccount: self.host.showLimit("channels", call)
            case .someUserTooManyChannels: onError("someUserTooMany")
            case .generic: onError("generic")
            }
        }))
    }
    func openInviteLink(url: String, call: LoomCall, onError: @escaping (String) -> Void) {
        let snapshot = stateValue.with { $0 }
        guard !snapshot.creatingLink, let link = snapshot.inviteLinks?.first(where: { $0.link == url }) else { return }
        if snapshot.initialFilter != snapshot.filter { updateDraft { $0.linkSaving = link.link } }
        syncBeforeLink(snapshot, applyOnSync: { $0.linkSaving = nil }, onError: { [weak self] in self?.updateDraft { $0.linkSaving = nil }; onError("generic") }) { [weak self] in
            self?.host.openSharedLink(snapshot.filter, link, call) { [weak self] in self?.replaceLink($0, with: $1) }
        }
    }
    func deleteLink(url: String, completion: @escaping (Bool) -> Void) {
        let snapshot = stateValue.with { $0 }
        guard let index = snapshot.inviteLinks?.firstIndex(where: { $0.link == url }), let link = snapshot.inviteLinks?[index] else { return }
        updateDraft { draft in if let i = draft.inviteLinks?.firstIndex(of: link) { draft.inviteLinks?.remove(at: i) } }
        let signal = engine.peers.deleteChatFolderLink(filterId: snapshot.filter.folderId, link: link) |> deliverOnMainQueue
        actionsDisposable.add(signal.start(error: { [weak self] _ in
            self?.updateDraft { draft in if var list = draft.inviteLinks { list.insert(link, at: min(index, list.count)); draft.inviteLinks = list } }
            completion(false)
        }, completed: { completion(true) }))
    }
    func save(_ call: LoomCall) {
        let snapshot = stateValue.with { $0 }, filter = snapshot.filter
        guard snapshot.initialFilter != filter else { saveLocal(filter, replacing: snapshot.savedFilter, savedOnServer: false); return call.reply() }
        call.waiveTimeout()
        call.onCancel((engine.peers.requestUpdateChatListFilter(id: filter.folderId, filter: filter) |> deliverOnMainQueue).start(error: { _ in call.fail("failed") }, completed: { [weak self] in
            if let self { self.saveLocal(self.stateValue.with { $0.filter }, savedOnServer: true) }
            call.reply()
        }).dispose)
    }
}

extension LoomAppDataAccountBackend {
    func startFoldersList(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let host = hooks.foldersHost(), let predicates = host.filterPredicates(call), let origin = call.origin else {
            emit(.null)
            return {}
        }
        let key = ObjectIdentifier(origin), store = foldersStore, engine = engine
        let counted: Signal<([(ChatListFilter, Int)], Bool), NoError> = combineLatest(chatListFilterPreferences(engine: engine) |> distinctUntilChanged, predicates)
        |> mapToSignal { filters, predicateForFilter -> Signal<([(ChatListFilter, Int)], Bool), NoError> in
            engine.account.postbox.transaction { tx in
                filters.list.map { filter -> (ChatListFilter, Int) in
                    (filter, predicateForFilter(filter).map(tx.getChatCountMatchingPredicate) ?? 0)
                }
            } |> map { ($0, filters.sidebar) }
        }
        let featuredKey = PreferencesKeys.chatListFiltersFeaturedState
        let suggested = engine.account.postbox.preferencesView(keys: [featuredKey]) |> map { $0.values[featuredKey]?.get(ChatListFiltersFeaturedState.self) }
        let showTags = engine.data.subscribe(TelegramEngine.EngineData.Item.ChatList.FiltersDisplayTags())
        let disposable = (combineLatest(host.appearanceTick(), counted, suggested, showTags) |> deliverOnMainQueue).start(next: { _, counted, suggested, showTags in
            let filters = counted.0.map(\.0)
            let featured = suggested?.filters.filter { value in !counted.0.contains { $0.0.folderData == value.data } } ?? []
            store.lists[key] = (filters, featured)
            let isPremium = host.isPremium()
            let rows: [Value] = counted.0.filter { isPremium || !$0.0.isAllChatsFilter }.map { filter, count in
                let info = host.iconInfo(filter), title = filter.folderTitle
                let entities: [Value] = (title?.entities ?? []).compactMap { entity in
                    guard case let .CustomEmoji(_, id) = entity.type, !entity.range.isEmpty else { return nil }
                    let offset = max(0, entity.range.lowerBound)
                    guard entity.range.upperBound > offset else { return nil }
                    return .record(["offset": .int(offset), "length": .int(entity.range.upperBound - offset), "fileId": .string(String(id))])
                }
                return .record([
                    "id": .string("\(filter.folderId)"), "icon": .string(info.image), "tagColor": .string(info.tagColor),
                    "all": .bool(filter.isAllChatsFilter), "shared": .bool(filter.folderData?.isShared == true),
                    "title": title.map { .string($0.text) } ?? .null, "entities": .list(entities),
                    "iconWidth": .int(info.width), "count": .int(count),
                ])
            }
            let suggestedRows: [Value] = featured.enumerated().map { .record(["index": .int($0), "title": .string($1.title.text), "text": .string($1.description)]) }
            emit(.record(["ready": true, "sidebar": .bool(counted.1), "showTags": .bool(showTags), "filters": .list(rows), "suggested": .list(suggestedRows)]))
        })
        return { disposable.dispose(); store.lists[key] = nil }
    }

    func startFolderEditor(_ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let host = hooks.foldersHost(), let initial = host.initialEditor(call), let origin = call.origin else {
            emit(.emptyUpdate)
            return {}
        }
        let key = ObjectIdentifier(origin), store = foldersStore
        let session = FolderEditorSession(engine: engine, hooks: hooks, host: host, filter: initial.filter, isNew: initial.isNew)
        store.editors[key] = session
        let disposable = session.start(emit)
        return { disposable.dispose(); if store.editors[key] === session { store.editors[key] = nil } }
    }

    static func movingFolder(in filters: [ChatListFilter], from: Int, to: Int, isPremium: Bool) -> [ChatListFilter] {
        let slots = filters.indices.filter { isPremium || !filters[$0].isAllChatsFilter }
        guard slots.indices.contains(from), slots.indices.contains(to) else { return filters }
        var shown = slots.map { filters[$0] }
        shown.insert(shown.remove(at: from), at: to)
        var copy = filters
        for (slot, filter) in zip(slots, shown) { copy[slot] = filter }
        return copy
    }

    func performFoldersAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host = hooks.foldersHost() else { return }
        let key = call.origin.map(ObjectIdentifier.init)
        func filter(_ idValue: Value) -> ChatListFilter? {
            guard let key, let id = Int32(idValue.text) else { return nil }
            return foldersStore.lists[key]?.filters.first { $0.folderId == id }
        }
        func updateFilters(_ transform: @escaping ([ChatListFilter]) -> [ChatListFilter]) {
            _ = engine.peers.updateChatListFiltersInteractively(transform).start()
        }
        func reply(_ event: String, _ value: Value) { if !event.isEmpty { call.send(event, [value]) } }
        let editor = key.flatMap { foldersStore.editors[$0] }
        switch requestAction.fields {
        case .foldersOpen(let inputId): if let f = filter(Value.string(inputId)) { host.menuAction("edit", f, call) }
        case .foldersAddChats(let inputId): if let f = filter(Value.string(inputId)) { host.menuAction("addChats", f, call) }
        case .foldersShare(let inputId): if let f = filter(Value.string(inputId)) { host.menuAction("share", f, call) }
        case .foldersCreate:
            let existing = key.flatMap { foldersStore.lists[$0]?.filters } ?? []
            host.openEditor(ChatListFilter.new(excludeIds: existing.map(\.folderId)), true, call)
        case .foldersLimitReached: host.showLimit("folders", call)
        case .foldersAddRecommended(let i):
            guard let key, let list = foldersStore.lists[key]?.featured, list.indices.contains(i) else { return }
            let featured = list[i]
            updateFilters { $0 + [ChatListFilter.new(excludeIds: $0.map(\.folderId)).replacingData(featured.data).replacingTitle(featured.title)] }
        case .foldersMove(let from, let to):
            guard from != to else { return }
            let isPremium = host.isPremium()
            updateFilters { Self.movingFolder(in: $0, from: from, to: to, isPremium: isPremium) }
        case .foldersSetSidebar(let on):
            _ = updateChatListFolderSettings(engine.account.postbox, { $0.withUpdatedSidebar(on).withUpdatedSidebarInteracted(true) }).start()
        case .foldersSetTags(let inputOn): engine.peers.updateChatListFiltersDisplayTags(isEnabled: inputOn)
        case .foldersTagsPremium: host.showTagsPremium(call)
        case .foldersDeleteShared(let inputId): if let f = filter(Value.string(inputId)) { host.deleteShared(f, call) }
        case .foldersRemove(let inputId):
            if let id = Int32(inputId) { updateFilters { $0.filter { $0.folderId != id } } }
        case .foldersSidebarSelect(let inputId):
            if let id = Int32(inputId), let found = host.sidebarEntry(call, id) { host.sidebarSelect(found.filter, found.selected, call) }
        case .foldersSidebarPerform(let inputId, let menu):
            guard let id = Int32(inputId), let found = host.sidebarEntry(call, id) else { return }
            switch menu {
            case "mute", "unmute":
                if let data = found.filter.folderData {
                    _ = engine.peers.updateMultiplePeerMuteSettings(peerIds: data.includePeers.peers, muted: menu == "mute").start()
                }
            case "markRead":
                guard let predicates = host.filterPredicates(call) else { return }
                let engine = self.engine
                _ = (combineLatest(predicates |> take(1), hooks.visibility |> take(1)) |> mapToSignal { predicateForFilter, visibility -> Signal<Never, NoError> in
                    guard var predicate = predicateForFilter(found.filter) else { return .complete() }
                    if !visibility.isPrivate { predicate.excludePeerIds.formUnion(visibility.hiddenPeerIds) }
                    let items: [(EngineChatList.Group, ChatListFilterPredicate?)] = [(.root, predicate)] + predicate.includeAdditionalPeerGroupIds.map { (EngineChatList.Group($0), predicate) }
                    return engine.messages.markAllChatsAsReadInteractively(items: items)
                }).start()
            default:
                host.menuAction(menu, found.filter, call)
            }
        case .foldersSidebarMove(let from, let to):
            guard from != to else { return }
            updateFilters { filters in
                guard filters.indices.contains(from), filters.indices.contains(to) else { return filters }
                var copy = filters; let item = copy.remove(at: from); copy.insert(item, at: to); return copy
            }
        case .foldersSidebarEdit: host.sidebarEdit(call)
        case .folderEditorSetTitle(let inputText, let inputEntities): editor?.setTitle(inputText, entities: Value.list(inputEntities))
        case .folderEditorToggleNameAnimation: editor?.toggleNameAnimation()
        case .folderEditorPickIcon(let inputAnchor): host.pickIcon(inputAnchor, call) { [weak editor] in editor?.updateEmoticon($0) }
        case .folderEditorAddInclude: editor?.editPeers(include: true, call: call)
        case .folderEditorAddExclude: editor?.editPeers(include: false, call: call)
        case .folderEditorRemoveInclude(let inputId): if let id = LoomAppDataRecords.peerId(inputId) { editor?.removePeer(id, include: true) }
        case .folderEditorRemoveExclude(let inputId): if let id = LoomAppDataRecords.peerId(inputId) { editor?.removePeer(id, include: false) }
        case .folderEditorOpenPeer(let inputId): if let id = LoomAppDataRecords.peerId(inputId) { host.openPeerInfo(id, call) }
        case .folderEditorSetColor(let inputColor): editor?.setColor(inputColor.map(Int32.init))
        case .folderEditorShowFolderTagsPremium: host.showTagsPremium(call)
        case .folderEditorCreateInviteLink(let event):
            editor?.createInviteLink(call: call) { reply(event, .string($0)) }
        case .folderEditorOpenInviteLink(let event, let inputUrl):
            editor?.openInviteLink(url: inputUrl, call: call) { reply(event, .string($0)) }
        case .folderEditorDeleteLink(let event, let inputUrl):
            editor?.deleteLink(url: inputUrl) { reply(event, .bool($0)) }
        default: break
        }
    }

    func saveFolderEditor(_ call: LoomCall) {
        guard let origin = call.origin, let editor = foldersStore.editors[ObjectIdentifier(origin)] else { return call.fail("cancelled") }
        editor.save(call)
    }

    func checkFoldersSidebarAllMuted(_ idText: String, _ call: LoomCall) {
        guard let host = hooks.foldersHost(), let id = Int32(idText), host.sidebarEntry(call, id) != nil else {
            return call.reply(.bool(false))
        }
        let engine = self.engine
        let signal = combineLatest(engine.peers.currentChatListFilters() |> take(1), hooks.visibility |> take(1))
        |> mapToSignal { filters, visibility -> Signal<Bool, NoError> in
            guard let data = filters.first(where: { $0.folderId == id })?.folderData else { return .single(false) }
            return engine.data.get(EngineDataList(data.includePeers.peers.filter(visibility.allowsActivity).map(TelegramEngine.EngineData.Item.Peer.NotificationSettings.init(id:))))
            |> map { list in !list.contains { if case .default = $0.muteState { true } else if case .unmuted = $0.muteState { true } else { false } } }
        }
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: { call.reply(.bool($0)) })
        call.onCancel { disposable.dispose() }
    }
}
