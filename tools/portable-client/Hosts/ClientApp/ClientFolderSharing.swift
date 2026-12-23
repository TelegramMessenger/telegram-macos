import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

protocol ClientFolderRequests: LoomFolderSharingRequests {
    func check(_ slug: String) -> Signal<ChatFolderLinkContents, CheckChatFolderLinkError>
    func suggestions(_ id: Int32) -> Signal<[PeerId], NoError>
}

extension LoomFolderSharingEngine: ClientFolderRequests {
    func check(_ slug: String) -> Signal<ChatFolderLinkContents, CheckChatFolderLinkError> { peers.checkChatFolderLink(slug: slug) }

    func suggestions(_ id: Int32) -> Signal<[PeerId], NoError> { peers.requestLeaveChatFolderSuggestions(folderId: id) }
}

final class ClientFolderSharing {
    private enum Content { case join(String, ChatFolderLinkContents), remove(ChatListFilter, [Peer], [PeerId]), links(ChatListFilter) }

    private final class Backend: LoomAppDataBackend {
        let hub = LoomAppDataHub()
        private let backend: LoomAppDataAccountBackend
        private let avatars: ClientAvatars

        init(_ backend: LoomAppDataAccountBackend, _ avatars: ClientAvatars) { (self.backend, self.avatars) = (backend, avatars) }

        func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { {} }

        func startScoped(_ request: LoomReadRequest, for call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { backend.startFolderSharing(request.fields, call, emit) ?? {} }

        func startScoped(_ request: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void { startScoped(request, for: call) { emit($0.value) } }

        func present(_ native: Any, for call: LoomCall) { for peer in native as? [Peer] ?? [] { _ = avatars.name(peer) } }

        func setting(_ key: String) -> LoomAppSetting? { nil }

        func perform(_ request: LoomActionRequest, _ call: LoomCall) { backend.performFolderSharing(request.fields, call) }

        func write(_ request: LoomWriteRequest, _ call: LoomCall) { backend.writeFolderSharing(request.fields, call) }
    }

    private final class Links {
        let changes = ValuePromise<[ExportedChatFolderLink]>(ignoreRepeated: true)
        private(set) var list: [ExportedChatFolderLink] { didSet { changes.set(list) } }

        init(_ list: [ExportedChatFolderLink]) {
            self.list = list
            changes.set(list)
        }

        func link(_ slug: String) -> ExportedChatFolderLink? { list.first { $0.slug == slug } }

        func change(_ slug: String?, _ link: ExportedChatFolderLink?) {
            guard let slug else { return list += [link].compactMap { $0 } }
            if let index = list.firstIndex(where: { $0.slug == slug }) { list.replaceSubrange(index ... index, with: [link].compactMap { $0 }) }
        }
    }

    weak var pages: ClientPages?
    let requests: any ClientFolderRequests
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let facts: () -> ClientFolderSettings.Facts
    private let loading = MetaDisposable()

    init(_ engine: TelegramEngine, requests: any ClientFolderRequests, labels: ClientLabels, avatars: ClientAvatars, facts: @escaping () -> ClientFolderSettings.Facts) {
        (self.engine, self.requests, self.labels, self.avatars, self.facts) = (engine, requests, labels, avatars, facts)
    }

    deinit { loading.dispose() }

    static func isShareable(_ peer: Peer) -> Bool {
        if let group = peer as? TelegramGroup {
            if case .creator = group.role { return true }
            return false
        }
        guard let channel = peer as? TelegramChannel, !channel.flags.contains(.requestToJoin) else { return false }
        return channel.addressName != nil || channel.adminRights?.rights.contains(.canInviteUsers) == true
    }

    func join(_ slug: String) {
        loading.set((requests.check(slug) |> deliverOnMainQueue).start(next: { [weak self] in self?.show(.join(slug, $0)) }, error: { [weak self] _ in self?.notice("ChatMessage.Folder.Expired") }))
    }

    func share(_ filter: ChatListFilter) {
        loading.set((requests.links(filter.id) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] in if let links = $0 { self?.show(.links(filter), links) } }))
    }

    func leave(_ filter: ChatListFilter) {
        guard case let .filter(id, _, _, data) = filter else { return }
        let included = engine.data.get(EngineDataList(data.includePeers.peers.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
        let joined = requests.suggestions(id) |> timeout(5, queue: .mainQueue(), alternate: .single([]))
        loading.set((combineLatest(included, joined) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] included, joined in
            guard let self else { return }
            guard joined.isEmpty else { return show(.remove(filter, included.compactMap { $0?._asPeer() }.filter { $0 is TelegramGroup || $0 is TelegramChannel }, joined)) }
            let hasLinks = data.hasSharedLinks, title = hasLinks ? "SharedFolder.Confirm.Delete" : "ChatList.Filter.Confirm.Remove.Header", text = hasLinks ? "SharedFolder.Confirm.Delete.Text" : "ChatList.Filter.Confirm.Remove.Text"
            pages?.ask(ClientDialog(title: labels.text(title), text: labels.text(text), ok: labels.text(hasLinks ? "Alert.OK" : "ChatList.Filter.Confirm.Remove.OK"), destructive: true)) { [requests] in if $0 == "ok" { let _ = requests.leave(id, []).start() } }
        }))
    }

    func limit(_ kind: String) {
        let facts = facts(), limits: [String: (String, Int)] = ["folders": ("Folders", facts.folders), "sharedFolders": ("SharedFolders", facts.sharedFolders), "sharedInvites": ("SharedFoldersInvites", facts.invites), "channels": ("Channels", facts.channels)]
        guard let (name, count) = limits[kind] else { return notice("Join.ChannelsTooMuch") }
        pages?.ask(ClientDialog(text: labels.text("Premium.Limit.Locked.\(name).Info", String(count)).replacingOccurrences(of: "**", with: ""), single: true))
    }

    func open(_ filter: ChatListFilter, _ link: ExportedChatFolderLink?, _ updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) {
        guard let pages, case let .filter(id, title, _, data) = filter else { return }
        let included = data.includePeers.peers, exposed = link?.peerIds ?? []
        var saved: ExportedChatFolderLink?, isDeleted = false
        let state: [String: Value] = ["folderName": .string(title.text), "includedIds": .record(LoomRecord(Dictionary(uniqueKeysWithValues: included.map { (String($0.toInt64()), true) }))),
                                      "link": link.map { ["url": .string($0.link), "title": .string($0.title), "peers": .list(exposed.map(Value.peerKey))] } ?? .null]
        let backend = backend { $0.folderLink = { _ in (id, link, included, exposed, Self.isShareable, { (saved, isDeleted) = ($0, $0 == nil) }) } }
        let screen = pages.make("folder.sharelink", state, backend: backend) { [weak pages] libraries in
            func text(_ arguments: [Value], _ index: Int) -> String { arguments.indices.contains(index) ? arguments[index].asString ?? "" : "" }
            libraries.implementAction("ui.modal") { arguments, call in
                var state: [String: Value] = [:]
                if arguments.count > 1, let fields = arguments[1].fields { for (name, value) in fields { state[name] = value } }
                pages?.prompt(state) { call.send(text(arguments, 2), [$0]) }
            }
            libraries.implementAction("ui.share") { _, _ in pages?.unavailable() }
            libraries.implementAction("ui.success") { _, _ in }
        }
        guard let screen else { return }
        pages.show(screen, button: link == nil ? nil : "ShareFolder.Done.Done", isAbove: true) {
            guard let link else { return }
            if $0 == "saved", let saved { updated(link, saved) }
            if $0 == "deleted", isDeleted { updated(link, nil) }
        }
    }

    private func backend(_ change: (inout LoomAppDataAccountHooks) -> Void) -> Backend {
        var hooks = LoomAppDataAccountHooks(folderSharing: { [requests] _ in requests })
        change(&hooks)
        return Backend(LoomAppDataAccountBackend(engine, hooks), avatars)
    }

    private func show(_ content: Content, _ exported: [ExportedChatFolderLink] = []) {
        guard let pages else { return }
        let peers: [Peer], title: ChatFolderTitle?, links = Links(exported)
        var mode = "links", filter: ChatListFilter?, slug: String?, joined: Set<PeerId> = [], chosen: Value = .null, id: Int32?
        switch content {
        case let .join(link, contents): (mode, slug, peers, title, joined, id) = ("join", link, contents.peers.map { $0._asPeer() }, contents.title, contents.alreadyMemberPeerIds, contents.localFilterId)
        case let .remove(folder, included, suggested): (mode, filter, peers, title, chosen, id) = ("remove", folder, included, folder.shownTitle, .list(suggested.map(Value.peerKey)), folder.id)
        case let .links(folder): (filter, peers, title, id) = (folder, [], folder.shownTitle, folder.id)
        }
        peers.forEach { _ = avatars.name($0) }
        var hasLinks = false
        if case let .filter(_, _, _, data)? = filter { hasLinks = data.hasSharedLinks }
        let rows = peers.map { peer -> Value in
            let channel = peer as? TelegramChannel
            var isChannel = false
            if case .broadcast? = channel?.info { isChannel = true }
            return ["id": .peerKey(peer.id), "title": .string(labels.title(peer)), "joined": .bool(joined.contains(peer.id)), "isChannel": .bool(isChannel), "isForum": .bool(channel?.flags.contains(.isForum) == true)]
        }
        let emoji = (title?.entities ?? []).compactMap { entity -> Value? in
            guard case let .CustomEmoji(_, file) = entity.type else { return nil }
            return ["offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "emoji": .string(String(file))]
        }
        let state: Value = ["mode": .string(mode), "name": .string(title?.text ?? ""), "nameEmoji": .list(emoji), "localFilterId": id.map { .int(Int($0)) } ?? .null, "hasSharedLinks": .bool(hasLinks), "defaultSelection": chosen, "peers": .list(rows)]
        let managesLinks = mode == "links", ids = peers.map(\.id)
        let backend = backend {
            $0.sharedFolder = { [weak self] _ in
                (ids, slug, nil, filter, managesLinks, links.changes.get(), links.link, links.change, { deleting in self?.limits(filter, links.list.filter { !deleting.contains($0.slug) }) ?? .never() }, Self.isShareable)
            }
        }
        let screen = pages.make("folder.sharing", ["folder": state], backend: backend) { [weak self] libraries in
            libraries.implementAction("ui.publish") { arguments, _ in
                guard let self, let event = arguments.first?.asList, event.count == 2 else { return }
                switch event[0].asString {
                case "navigate": if let id = event[1].asInt.flatMap(Int32.init(exactly:)) { self.pages?.folder(id) }
                case "limit": self.limit(event[1].asString ?? "")
                case "open":
                    let link = event[1].asString.flatMap(links.link)
                    if let filter, event[1] == .null || link != nil { self.open(filter, link) { links.change($0.slug, $1) } }
                default: break
                }
            }
        }
        if let screen { pages.show(screen, button: managesLinks ? nil : "Modal.OK") }
    }

    private func limits(_ filter: ChatListFilter?, _ links: [ExportedChatFolderLink]) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
        let facts = facts()
        var isCounted = false
        if case let .filter(_, _, _, data)? = filter { isCounted = data.isShared && data.hasSharedLinks }
        return engine.peers.updatedChatListFilters() |> take(1) |> map { filters in
            let shared = filters.filter { if case let .filter(_, _, _, data) = $0 { data.isShared } else { false } }.count, isFull = !isCounted && shared >= facts.sharedFolders
            return (isFull, (!facts.isPremium || !isFull) && links.count >= facts.invites)
        }
    }

    private func notice(_ key: String) { pages?.ask(ClientDialog(text: labels.text(key), single: true)) }
}

private extension ChatListFilter {
    var shownTitle: ChatFolderTitle? {
        if case let .filter(_, title, _, _) = self { return title }
        return nil
    }
}

private extension ClientPages {
    func prompt(_ state: [String: Value], _ done: @escaping (Value) -> Void) {
        let screen = make("input.text", state) { [weak self] libraries in libraries.implementAction("navigate.back") { _, _ in self?.closeModal() } }
        if let screen { show(screen, button: "Modal.Save", focus: ["text"], size: CGSize(width: 340, height: 200), isAbove: true, done) }
    }
}
