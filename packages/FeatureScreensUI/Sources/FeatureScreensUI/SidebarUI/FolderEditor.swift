import ChatInputText
import FeatureNavigation
import Foundation
import HiddenChats
import InputDataUI
import LocalAnimations
import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

final class FolderEditor {
    private struct Draft: Equatable {
        var filter: ChatListFilter, stored: ChatListFilter, isNew: Bool, isStored: Bool
        var isCreatingLink = false, isGone = false, links: [ExportedChatFolderLink]?, savingLink: String?
    }
    private let context: any AccountContextProtocol, environment: SidebarUIEnvironment
    private let promise: ValuePromise<Draft>, disposables = DisposableSet()
    private var draft: Draft { didSet { promise.set(draft) } }
    private var peers: TelegramEngine.Peers { context.engine.peers }
    var avatars: (any LoomPeerAvatarSource)?
    var isNew: Bool { draft.isNew }

    init(_ context: any AccountContextProtocol, _ environment: SidebarUIEnvironment, filter: ChatListFilter, isNew: Bool) {
        (self.context, self.environment) = (context, environment)
        draft = Draft(filter: filter, stored: filter, isNew: isNew, isStored: !isNew, links: isNew ? [] : nil)
        promise = ValuePromise(draft, ignoreRepeated: true)
        disposables.add((peers.updatedChatListFilters() |> deliverOnMainQueue).start(next: { [weak self] in self?.follow($0) }))
        guard !isNew else { return }
        disposables.add((peers.getExportedChatFolderLinks(id: filter.folderId) |> deliverOnMainQueue).start(next: { [weak self] in self?.draft.links = $0 ?? [] }))
    }
    deinit { disposables.dispose() }

    func observe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let engine = context.engine
        func stored(_ ids: [EnginePeer.Id]) -> Signal<[EnginePeer], NoError> {
            ids.isEmpty ? .single([]) : engine.data.get(EngineDataList(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map { $0.compactMap { $0 } }
        }
        return (combineLatest(appearanceSignal, promise.get(), HiddenChatsContext.context(for: context.account).visibility) |> mapToSignal { _, draft, hidden in
            let data = draft.filter.data
            return combineLatest(stored((data?.includePeers.peers ?? []).filter(hidden.isVisible)), stored((data?.excludePeers ?? []).filter(hidden.isVisible))) |> map { (draft, hidden, $0, $1) }
        } |> deliverOnMainQueue).start(next: { [weak self] in update(self?.record($0, $1, included: $2, excluded: $3) ?? .null) }).dispose
    }

    private func record(_ draft: Draft, _ hidden: HiddenChatsVisibility, included: [EnginePeer], excluded: [EnginePeer]) -> Value {
        let filter = draft.filter, data = filter.data, limits = context.premiumLimits
        let categories = folderCategories.filter { data?.allCategories.contains($0.value) == true }.map { ($0.name, TelegramFilterCategory(category: $0.value)) }
        avatars?.update(categories.map(\.1) + (included + excluded).map { $0._asPeer() })
        func rows(_ peers: [EnginePeer]) -> Value {
            .list(peers.map { ["id": .peerKey($0.id), "title": .string($0._asPeer().chatTitle(for: context.peerId)), "avatar": .string(LoomPeerAvatars.savedLookName($0.id, accountPeerId: context.peerId))] })
        }
        return [
            "ready": true, "gone": .bool(draft.isGone), "isNew": .bool(draft.isNew), "changed": .bool(draft.filter != draft.stored), "isPremium": .bool(context.isPremium),
            "isShared": .bool(data?.isShared == true), "isAllChats": .bool(draft.filter.isAllChats),
            "defaultLimit": .int(limits.value(.folderChats, premium: false)), "premiumLimit": .int(limits.value(.folderChats, premium: true)),
            "title": filter.isAllChats ? .null : .string(filter.title), "titleEntities": ChatTextRecords.records(filter.entities), "animated": .bool(filter.enableAnimations),
            "iconName": .string(FolderIcon(draft.filter).emoticon.iconName), "color": .optionalInt(data?.color?.rawValue),
            "colors": .list((0 ..< 7).map { ["index": .int($0), "hex": .string(theme.colors.peerColors($0).bottom.hexString)] }),
            "categoryPeers": .record(LoomRecord(Dictionary(uniqueKeysWithValues: categories.map { ($0, ["id": .peerKey($1.id), "categoryName": .string($0)]) }))),
            "includePeers": rows(included), "includePeerCount": .int(data?.includePeers.peers.count ?? 0),
            "excludePeers": rows(excluded), "excludePeerIds": .list((data?.excludePeers ?? []).map { .peerKey($0) }),
            "creatingLink": .bool(draft.isCreatingLink), "linkSaving": .optionalString(draft.savingLink),
            "inviteLinks": draft.links.map { .list($0.map { link in
                ["url": .string(link.link), "title": .string(link.title), "chatCount": .int(link.peerIds.filter(hidden.allowsActivity(from:)).count), "revoked": .bool(link.isRevoked)]
            }) } ?? .null,
        ]
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        func reply(_ event: String) -> (Value) -> Void { { if !event.isEmpty { call.send(event, [$0]) } } }
        switch request.fields {
        case .folderEditorEdit(let change): draft.filter = Self.edit(draft.filter, change)
        case .folderEditorAddInclude: pick(include: true)
        case .folderEditorAddExclude: pick(include: false)
        case .folderEditorPickIcon(let anchor):
            guard let view = call.ownerScreen?.platformView, let popover = LoomScreens.controller("settings.folders.icon", context: context, onResult: { [weak self] picked in
                guard let self, case let .filter(id, title, _, data) = draft.filter else { return }
                draft.filter = .filter(id: id, title: title, emoticon: picked.asString, data: data)
            }) as? LoomScreenController else { return }
            LoomPopovers.show(popover, in: view, element: anchor, edge: .minX, inset: NSMakePoint(0, -45))
        case .folderEditorCreateInviteLink(let event): createLink(failed: reply(event))
        case .folderEditorOpenInviteLink(let event, let url): openLink(url, failed: reply(event))
        case .folderEditorDeleteLink(let event, let url): deleteLink(url, done: reply(event))
        default: break
        }
    }

    static func edit(_ filter: ChatListFilter, _ change: LoomRecord) -> ChatListFilter {
        guard case .filter(let id, var title, let icon, var data) = filter else { return filter }
        if let text = change["title"]?.asString {
            title = ChatFolderTitle(text: text, entities: ChatTextRecords.messageEntities(text, change["entities"]), enableAnimations: change["animated"] == true)
        }
        if let color = change["color"] { data.color = color.asInt.flatMap { PeerNameColor(rawValue: Int32($0)) } }
        if let removed = change["removed"].flatMap({ Int64($0.text) }).map({ EnginePeer.Id($0) }) {
            data.includePeers.setPeers(data.includePeers.peers.filter { $0 != removed })
            data.excludePeers.removeAll { $0 == removed }
        }
        if let names = change["categories"]?.asList {
            data.allCategories = folderCategories.reduce(into: []) { if names.contains(.string($1.name)) { $0.insert($1.value) } }
        }
        return .filter(id: id, title: title, emoticon: icon, data: data)
    }
    private func pick(include: Bool) {
        guard case let opened = draft.filter, let data = opened.data else { return }
        environment.pickFolderPeers(data, context: context, categories: folderCategories.map(\.value).filter { ChatListFilterPeerCategories.all.contains($0) == include }, include: include) { [weak self] update in
            if let self { draft.filter = Self.changes(of: opened.withUpdatedData(update(data)), since: opened, in: draft.filter) }
            return .complete()
        }
    }

    static func changes(of filter: ChatListFilter, since stored: ChatListFilter, in live: ChatListFilter) -> ChatListFilter {
        func latest<T: Equatable>(_ edited: T, _ opened: T, _ live: T) -> T { edited == opened ? live : edited }
        guard case let .filter(_, title, icon, new) = filter, case let .filter(_, oldTitle, oldIcon, old) = stored, case .filter(let id, let liveTitle, let liveIcon, var data) = live, live != stored else { return filter }
        (data.isShared, data.color) = (latest(new.isShared, old.isShared, data.isShared), latest(new.color, old.color, data.color))
        data.allCategories = data.allCategories.subtracting(old.allCategories.subtracting(new.allCategories)).union(new.allCategories.subtracting(old.allCategories))
        for id in old.includePeers.peers where !new.includePeers.peers.contains(id) { _ = data.includePeers.removePeer(id) }
        data.excludePeers.removeAll { old.excludePeers.contains($0) && !new.excludePeers.contains($0) }
        for id in new.includePeers.peers.reversed() where !old.includePeers.peers.contains(id) { _ = data.addIncludePeer(peerId: id) }
        for id in new.excludePeers where !old.excludePeers.contains(id) { _ = data.addExcludePeer(peerId: id) }
        return .filter(id: id, title: latest(title, oldTitle, liveTitle), emoticon: latest(icon, oldIcon, liveIcon), data: data)
    }
    static func storing(_ filter: ChatListFilter, replacing stored: ChatListFilter?, in filters: [ChatListFilter]) -> [ChatListFilter] {
        guard let stored else { return filters + [filter] }
        return filters.map { $0.folderId == filter.folderId ? changes(of: filter, since: stored, in: $0) : $0 }
    }
    private func store(_ filter: ChatListFilter, replacing stored: ChatListFilter?) {
        _ = peers.updateChatListFiltersInteractively { Self.storing(filter, replacing: stored, in: $0) }.start()
        (draft.stored, draft.isNew) = (filter, false)
    }
    private func follow(_ filters: [ChatListFilter]) {
        guard let live = filters.first(where: { $0.folderId == draft.filter.folderId }) else { return draft.isGone = draft.isStored }
        (draft.filter, draft.stored, draft.isStored) = (Self.changes(of: draft.filter, since: draft.stored, in: live), live, true)
    }
    private func sync(failed: @escaping () -> Void, done: @escaping (FolderEditor) -> Void) -> Disposable {
        let filter = draft.filter, stored = draft.isNew ? nil : draft.stored
        let request: Signal<Never, RequestUpdateChatListFilterError> = filter == draft.stored || draft.isGone ? .complete() : peers.requestUpdateChatListFilter(id: filter.id, filter: filter) |> deliverOnMainQueue
        return request.start(error: { _ in failed() }, completed: { [weak self] in
            guard let self else { return }
            store(filter, replacing: stored)
            done(self)
        })
    }
    func save(_ call: LoomCall) {
        if draft.filter != draft.stored { call.waiveTimeout() }
        call.onCancel(sync(failed: { call.fail("failed") }, done: { _ in call.reply() }).dispose)
    }

    private func createLink(failed: @escaping (Value) -> Void) {
        guard let data = draft.filter.data, !draft.isCreatingLink else { return }
        draft.isCreatingLink = true
        disposables.add(sync(failed: { [weak self] in
            self?.draft.isCreatingLink = false
            failed("generic")
        }) { editor in
            let filter = editor.draft.filter
            let shared = editor.context.engine.data.get(EngineDataList(data.includePeers.peers.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
            editor.disposables.add((combineLatest(shareFolderPremiumLimits(context: editor.context, current: filter, links: editor.draft.links), shared) |> deliverOnMainQueue).start(next: { [weak editor] limits, peers in
                guard let editor else { return }
                if !peers.contains(where: { $0.map { editor.environment.peerCanBeSharedInFolder($0) } == true }) {
                    editor.showLink(filter, nil)
                } else if limits.limitFilters || limits.limitInvites {
                    editor.draft.isCreatingLink = false
                    editor.showLimit(limits.limitFilters ? .sharedFolders : .sharedInvites)
                } else { editor.export(data.includePeers.peers, failed: failed) }
            }))
        })
    }
    private func export(_ ids: [EnginePeer.Id], failed: @escaping (Value) -> Void) {
        disposables.add((peers.exportChatFolder(filterId: draft.filter.folderId, title: "", peerIds: ids) |> deliverOnMainQueue).start(next: { [weak self] link in
            guard let self else { return }
            if var data = draft.filter.data {
                data.isShared = true
                for id in link.peerIds.reversed() { _ = data.includePeers.addPeer(id) }
                draft.filter = draft.filter.withUpdatedData(data)
            }
            draft.links?.append(link)
            store(draft.filter, replacing: draft.stored)
            showLink(draft.filter, link)
        }, error: { [weak self] error in
            guard let self else { return }
            draft.isCreatingLink = false
            switch error {
            case .limitExceeded: showLimit(.sharedInvites)
            case .sharedFolderLimitExceeded: showLimit(.sharedFolders)
            case .tooManyChannels: AppActions.perform(.featureShowInactiveChannels, context, (.join, nil))
            case .tooManyChannelsInAccount: showLimit(.channels)
            case .someUserTooManyChannels: failed("someUserTooMany")
            case .generic: failed("generic")
            }
        }))
    }
    private func showLimit(_ kind: PremiumLimitKind) { AppActions.perform(.featureShowPremiumLimit, context, (kind, nil)) }
    private func showLink(_ filter: ChatListFilter, _ link: ExportedChatFolderLink?) {
        draft.isCreatingLink = false
        environment.openSharedFolderLink(filter: filter, link: link) { [weak self] old, new in
            guard let self else { return }
            if let index = draft.links?.firstIndex(where: { $0.link == old.link }) { draft.links?.replaceSubrange(index ... index, with: new.map { [$0] } ?? []) }
        }
    }
    private func openLink(_ url: String, failed: @escaping (Value) -> Void) {
        guard !draft.isCreatingLink, let link = draft.links?.first(where: { $0.link == url }) else { return }
        let filter = draft.filter
        if filter != draft.stored { draft.savingLink = url }
        disposables.add(sync(failed: { [weak self] in
            self?.draft.savingLink = nil
            failed("generic")
        }) { editor in
            editor.draft.savingLink = nil
            editor.showLink(filter, link)
        })
    }
    private func deleteLink(_ url: String, done: @escaping (Value) -> Void) {
        guard let index = draft.links?.firstIndex(where: { $0.link == url }), let link = draft.links?.remove(at: index) else { return }
        disposables.add((peers.deleteChatFolderLink(filterId: draft.filter.folderId, link: link) |> deliverOnMainQueue).start(error: { [weak self] _ in
            if let count = self?.draft.links?.count { self?.draft.links?.insert(link, at: min(index, count)) }
            done(false)
        }, completed: { done(true) }))
    }
}
