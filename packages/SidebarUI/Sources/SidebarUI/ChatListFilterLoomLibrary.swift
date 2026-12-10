import ModalAlerts
import FoundationUtils
import Cocoa
import HiddenChatHooks
import PeerAvatarHooks
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private struct FolderSelection {
    let filter: ChatListFilter
    let environment: SidebarUIEnvironment
    var data: ChatListFilterData? { filter.data }

    private static let includeCategories: [ChatListFilterPeerCategories] = [.contacts, .nonContacts, .groups, .channels, .bots]
    private static let excludeCategories: [ChatListFilterPeerCategories] = [.excludeMuted, .excludeRead, .excludeArchived]

    func contains(_ category: ChatListFilterPeerCategories) -> Bool {
        guard let data else { return false }
        switch category {
        case .excludeMuted: return data.excludeMuted
        case .excludeRead: return data.excludeRead
        case .excludeArchived: return data.excludeArchived
        default: return data.categories.contains(category)
        }
    }

    var additionIncludeItems: [Peer] {
        data?.isShared == false ? Self.includeCategories.map(environment.categoryPeer) : []
    }

    var selectedIncludeItems: [Peer] {
        Self.includeCategories.filter(contains).map(environment.categoryPeer)
    }

    var additionExcludeItems: [Peer] {
        Self.excludeCategories.map(environment.categoryPeer)
    }

    var selectedExcludeItems: [Peer] {
        Self.excludeCategories.filter(contains).map(environment.categoryPeer)
    }
}

enum ChatListFilterLoomLibrary {
    private static let categoryNames: [ChatListFilterPeerCategories: String] = [
        .groups: "groups",
        .channels: "channels",
        .contacts: "contacts",
        .nonContacts: "nonContacts",
        .bots: "bots",
        .excludeMuted: "excludeMuted",
        .excludeRead: "excludeRead",
        .excludeArchived: "excludeArchived",
    ]

    static func make(context: any AccountContextProtocol, environment: SidebarUIEnvironment, filter: ChatListFilter, isNew: Bool) -> (libraries: LoomLibraries, images: ChatListFilterImages) {
        let images = ChatListFilterImages(account: context.account, environment: environment, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let store = ChatListFilterStore(context: context, environment: environment, images: images, filter: filter, isNew: isNew)
        let libraries = LoomLibraries([LoomTelegramLibraries.folderEditor, LoomTelegramLibraries.ui])
        libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
        libraries.implementSource("folderEditor.state") { _, _, update in
            store.subscribe(update)
        }
        libraries.implementAction("folderEditor.setTitle") { args, _ in
            guard args.count >= 2 else { return }
            store.setTitle(args[0].text, entities: args[1])
        }
        libraries.implementAction("folderEditor.toggleNameAnimation") { _, _ in
            store.toggleNameAnimation()
        }
        libraries.implementAction("folderEditor.pickIcon") { args, call in
            guard let anchor = args.first?.text, let view = call.origin as? LoomView, let anchorView = view.popoverAnchor(id: anchor) else { return }
            guard let controller = ChatListFilterFolderIconController(context, environment: environment, select: { [weak store] icon in
                store?.updateIcon(icon)
            }) else { return }
            showPopover(for: anchorView, with: controller, edge: .minX, inset: NSMakePoint(0, -45))
        }
        libraries.implementAction("folderEditor.addInclude") { _, _ in
            store.addInclude()
        }
        libraries.implementAction("folderEditor.addExclude") { _, _ in
            store.addExclude()
        }
        libraries.implementAction("folderEditor.removeInclude") { args, _ in
            guard let raw = args.first.flatMap({ Int64($0.text) }) else { return }
            store.removeIncluded(PeerId(raw))
        }
        libraries.implementAction("folderEditor.removeExclude") { args, _ in
            guard let raw = args.first.flatMap({ Int64($0.text) }) else { return }
            store.removeExcluded(PeerId(raw))
        }
        libraries.implementAction("folderEditor.openPeer") { args, _ in
            guard let raw = args.first.flatMap({ Int64($0.text) }) else { return }
            environment.openPeerInfo(PeerId(raw))
        }
        libraries.implementAction("folderEditor.setColor") { args, _ in
            let color = args.first?.asInt.map { Int32($0) }
            store.setColor(color)
        }
        libraries.implementAction("folderEditor.showFolderTagsPremium") { _, _ in
            environment.showFolderTagsPremium()
        }
        libraries.implementAction("folderEditor.createInviteLink") { args, call in
            let event = args.first?.text ?? ""
            store.createInviteLink { error in
                if !event.isEmpty {
                    call.send(event, [.string(error)])
                }
            }
        }
        libraries.implementAction("folderEditor.openInviteLink") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            let url = args[1].text
            store.openInviteLink(url: url) { error in
                if !event.isEmpty {
                    call.send(event, [.string(error)])
                }
            }
        }
        libraries.implementAction("folderEditor.copyLink") { args, _ in
            guard let url = args.first?.text else { return }
            environment.copyToClipboard(url)
        }
        libraries.implementAction("folderEditor.deleteLink") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            let url = args[1].text
            store.deleteLink(url: url) { ok in
                if !event.isEmpty {
                    call.send(event, [.bool(ok)])
                }
            }
        }
        libraries.implementAction("folderEditor.save") { args, call in
            let event = args.first?.text ?? ""
            store.save { status in
                if !event.isEmpty {
                    call.send(event, [.string(status)])
                }
            }
        }
        return (libraries, images)
    }

    static func record(
        filter: ChatListFilter,
        isNew: Bool,
        isPremium: Bool,
        nameAnimation: Bool,
        titleRevision: Int,
        includePeers: [Peer],
        excludePeers: [Peer],
        inviteLinks: [ExportedChatFolderLink]?,
        creatingLink: Bool,
        linkSaving: String?,
        visibility: FeatureHiddenChatsVisibility,
        environment: SidebarUIEnvironment,
        images: ChatListFilterImages,
        changed: Bool = false
    ) -> Value {
        let data = filter.data
        func peerRecord(_ peer: Peer) -> Value {
            let id = Value.string(String(peer.id.toInt64()))
            if let category = peer as? TelegramFilterCategory, let name = categoryNames[category.category] {
                return .record(["id": id, "categoryName": .string(name)])
            }
            return .record(["id": id, "title": .string(peer.displayTitle)])
        }
        let selection = FolderSelection(filter: filter, environment: environment)
        var categoryPeers: [String: Value] = [:]
        for (category, name) in categoryNames where selection.contains(category) {
            let peer = environment.categoryPeer(category)
            images.avatars.update([peer])
            categoryPeers[name] = peerRecord(peer)
        }
        images.avatars.update(includePeers)
        images.avatars.update(excludePeers)
        let swatches: [Value] = (0 ..< 7).map { index in
            let pair = images.colorSwatch(index)
            return .record([
                "index": .int(index),
                "hex": .string(theme.colors.peerColors(index).bottom.hexString),
                "fill": .string(pair.fill),
                "ring": .string(pair.ring),
            ])
        }
        let linkRecords: [Value]? = inviteLinks?.map { link in
            .record([
                "url": .string(link.link),
                "title": .string(link.title),
                "chatCount": .int(link.peerIds.filter { visibility.allowsActivity(from: $0) }.count),
                "revoked": .bool(link.isRevoked),
            ])
        }
        let title = filter.customTitle
        let fields: [String: Value] = [
            "ready": .bool(true),
            "isNew": .bool(isNew),
            "changed": .bool(changed),
            "isPremium": .bool(isPremium),
            "isShared": .bool(data?.isShared ?? false),
            "categoryMask": .int(Int(data?.categories.rawValue ?? 0)),
            "allCategoryMask": .int(Int(ChatListFilterPeerCategories.all.rawValue)),
            "categoryPeers": .record(categoryPeers),
            "includePeerCount": .int(data?.includePeers.peers.count ?? 0),
            "excludePeerIds": .list((data?.excludePeers ?? []).map { .string(String($0.toInt64())) }),
            "defaultLimit": .int(environment.limits.dialog_filters_chats_limit_default),
            "premiumLimit": .int(environment.limits.dialog_filters_chats_limit_premium),
            "isAllChats": .bool(filter.isAllChats),
            "title": title.map { .string($0.text) } ?? .null,
            "titleEntities": LoomInputRichText.records(title?.entities ?? []),
            "titleSpans": title.map { ChatListFiltersLoomLibrary.spans($0.text, $0.entities) } ?? .list([]),
            "titleRevision": .int(titleRevision),
            "nameAnimation": .bool(nameAnimation),
            "icon": .string(images.icon(FolderIcon(filter))),
            "includePeers": .list(includePeers.map(peerRecord)),
            "excludePeers": .list(excludePeers.map(peerRecord)),
            "color": data?.color.map { .int(Int($0.rawValue)) } ?? .null,
            "colors": .list(swatches),
            "inviteLinks": linkRecords.map(Value.list) ?? .null,
            "creatingLink": .bool(creatingLink),
            "linkSaving": linkSaving.map(Value.string) ?? .null,
        ]
        return .record(fields)
    }
}

private final class ChatListFilterStore {
    private struct Draft: Equatable {
        var filter: ChatListFilter
        var initialFilter: ChatListFilter
        var isNew: Bool
        var changedName: Bool
        var titleRevision: Int
        var inviteLinks: [ExportedChatFolderLink]?
        var creatingLink: Bool
        var linkSaving: String?
        var nameAnimation: Bool
    }

    private let context: any AccountContextProtocol
    private let environment: SidebarUIEnvironment
    private let images: ChatListFilterImages
    private let statePromise: ValuePromise<Draft>
    private let stateValue: Atomic<Draft>
    private var disposable: Disposable?
    private let actionsDisposable = DisposableSet()
    private var linksStarted = false
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextId = 0
    private var last: Value = .record(["ready": .bool(false)])

    private var maximumPeers: Int {
        context.isPremium ? environment.limits.dialog_filters_chats_limit_premium : environment.limits.dialog_filters_chats_limit_default
    }

    init(context: any AccountContextProtocol, environment: SidebarUIEnvironment, images: ChatListFilterImages, filter: ChatListFilter, isNew: Bool) {
        self.context = context
        self.environment = environment
        self.images = images
        var initial = Draft(
            filter: filter,
            initialFilter: filter,
            isNew: isNew,
            changedName: !isNew,
            titleRevision: 0,
            inviteLinks: isNew ? [] : nil,
            creatingLink: false,
            linkSaving: nil,
            nameAnimation: isNew || filter.enableAnimations
        )
        Self.applyDefaultTitleIfNeeded(&initial)
        self.statePromise = ValuePromise(initial, ignoreRepeated: true)
        self.stateValue = Atomic(value: initial)
    }

    deinit {
        disposable?.dispose()
        actionsDisposable.dispose()
    }

    private func updateDraft(_ f: (Draft) -> Draft) {
        statePromise.set(stateValue.modify(f))
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = update
        update(last)
        if disposable == nil { start() }
        return { [weak self] in
            self?.subscribers[id] = nil
            if self?.subscribers.isEmpty == true {
                self?.disposable?.dispose()
                self?.disposable = nil
            }
        }
    }

    private func start() {
        if !linksStarted {
            linksStarted = true
            let draft = stateValue.with { $0 }
            if !draft.isNew {
                let signal = context.engine.peers.getExportedChatFolderLinks(id: draft.filter.sidebarId) |> map { $0 ?? [] } |> deliverOnMainQueue
                actionsDisposable.add(signal.start(next: { [weak self] links in
                    self?.updateDraft { current in
                        var current = current
                        current.inviteLinks = links
                        return current
                    }
                }))
            }
        }
        let context = self.context
        let signal = combineLatest(queue: prepareQueue, appearanceSignal, statePromise.get(), FeatureHiddenChatsHooks.context(for: context.account).visibility)
        |> mapToSignal { appearance, draft, visibility -> Signal<(Appearance, Draft, FeatureHiddenChatsVisibility, [Peer], [Peer]), NoError> in
            return context.account.postbox.transaction { transaction -> ([Peer], [Peer]) in
                switch draft.filter {
                case .allChats:
                    return ([], [])
                case let .filter(_, _, _, data):
                    let inc = data.includePeers.peers.filter { visibility.isVisible($0) }.compactMap { transaction.getPeer($0) }
                    let exc = data.excludePeers.filter { visibility.isVisible($0) }.compactMap { transaction.getPeer($0) }
                    return (inc, exc)
                }
            } |> map { (appearance, draft, visibility, $0.0, $0.1) }
        } |> deliverOnMainQueue
        disposable = signal.start(next: { [weak self] appearance, draft, visibility, includePeers, excludePeers in
            guard let self else { return }
            self.images.use(appearance.presentation)
            self.last = ChatListFilterLoomLibrary.record(
                filter: draft.filter,
                isNew: draft.isNew,
                isPremium: self.context.isPremium,
                nameAnimation: draft.nameAnimation,
                titleRevision: draft.titleRevision,
                includePeers: includePeers,
                excludePeers: excludePeers,
                inviteLinks: draft.inviteLinks,
                creatingLink: draft.creatingLink,
                linkSaving: draft.linkSaving,
                visibility: visibility,
                environment: self.environment,
                images: self.images,
                changed: draft.filter != draft.initialFilter
            )
            for update in self.subscribers.values { update(self.last) }
        })
    }

    private static func defaultTitle(for type: ChatListFilterType) -> String? {
        switch type {
        case .generic: return nil
        case .unmuted: return L.chatList.filterTilteDefaultUnmuted
        case .unread: return L.chatList.filterTilteDefaultUnread
        case .channels: return L.chatList.filterTilteDefaultChannels
        case .groups: return L.chatList.filterTilteDefaultGroups
        case .bots: return L.chatList.filterTilteDefaultBots
        case .contacts: return L.chatList.filterTilteDefaultContacts
        case .nonContacts: return L.chatList.filterTilteDefaultNonContacts
        }
    }

    private static func applyDefaultTitleIfNeeded(_ draft: inout Draft) {
        guard !draft.changedName, let name = defaultTitle(for: chatListFilterType(draft.filter)) else { return }
        let updated = draft.filter.withUpdatedTitle(string: name, entities: [], enableAnimations: draft.nameAnimation)
        if updated != draft.filter {
            draft.filter = updated
            draft.titleRevision += 1
        }
    }

    func setTitle(_ text: String, entities: Value) {
        let parsed = LoomInputRichText.messageEntities(text, entities)
        updateDraft { current in
            var current = current
            current.changedName = true
            current.filter = current.filter.withUpdatedTitle(string: text, entities: parsed, enableAnimations: current.nameAnimation)
            return current
        }
    }

    func toggleNameAnimation() {
        updateDraft { current in
            var current = current
            current.nameAnimation = !current.nameAnimation
            current.filter = current.filter.withUpdatedTitle(string: current.filter.title, entities: current.filter.entities, enableAnimations: current.nameAnimation)
            return current
        }
    }

    func updateIcon(_ icon: FolderIcon) {
        updateDraft { current in
            var current = current
            if case let .filter(id, title, _, data) = current.filter {
                current.filter = .filter(id: id, title: title, emoticon: icon.emoticon.emoji, data: data)
            }
            return current
        }
    }

    func addInclude() {
        let environment = self.environment
        let context = self.context
        let maximumPeers = self.maximumPeers
        let selection = stateValue.with { FolderSelection(filter: $0.filter, environment: environment) }
        guard let data = selection.data else { return }
        let includeVisibility = FeatureHiddenChatsHooks.context(for: context.account).current
        let defaultSelected = Set(data.includePeers.peers.filter { includeVisibility.allowsActivity(from: $0) } + selection.selectedIncludeItems.map { $0.id })
        environment.selectPeers(defaultSelectedIds: defaultSelected, categories: selection.additionIncludeItems, limit: Int(maximumPeers), limitReachedText: L.chatList.filterIncludeLimitReachedNew(Int(maximumPeers)), callback: { [weak self] peerIds in
            self?.updateDraft { current in
                var current = current
                let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
                current.filter = sidebarFilterIncluding(current.filter, peerIds: peerIds, maximumPeers: maximumPeers, categoryForPeer: environment.category, keepsUnlisted: { !visibility.isVisible($0) })
                Self.applyDefaultTitleIfNeeded(&current)
                return current
            }
            return .complete()
        })
    }

    func addExclude() {
        let environment = self.environment
        let context = self.context
        let maximumPeers = self.maximumPeers
        let selection = stateValue.with { FolderSelection(filter: $0.filter, environment: environment) }
        guard let data = selection.data else { return }
        let excludeVisibility = FeatureHiddenChatsHooks.context(for: context.account).current
        let defaultSelected = Set(data.excludePeers.filter { excludeVisibility.allowsActivity(from: $0) } + selection.selectedExcludeItems.map { $0.id })
        environment.selectPeers(defaultSelectedIds: defaultSelected, categories: selection.additionExcludeItems, limit: Int(maximumPeers), limitReachedText: L.chatList.filterExcludeLimitReachedNew(Int(maximumPeers)), callback: { [weak self] peerIds in
            self?.updateDraft { current in
                var current = current
                let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
                current.filter = sidebarFilterExcluding(current.filter, peerIds: peerIds, maximumPeers: maximumPeers, categoryForPeer: environment.category, keepsUnlisted: { !visibility.isVisible($0) })
                Self.applyDefaultTitleIfNeeded(&current)
                return current
            }
            return .complete()
        })
    }

    func removeIncluded(_ peerId: PeerId) {
        let environment = self.environment
        updateDraft { current in
            var current = current
            if case let .filter(id, title, emoticon, data) = current.filter {
                var data = data
                var peers = data.includePeers.peers
                peers.removeAll(where: { $0 == peerId })
                data.includePeers.setPeers(peers)
                if let category = environment.category(for: peerId) {
                    data.categories.remove(category)
                }
                current.filter = .filter(id: id, title: title, emoticon: emoticon, data: data)
            }
            Self.applyDefaultTitleIfNeeded(&current)
            return current
        }
    }

    func removeExcluded(_ peerId: PeerId) {
        let environment = self.environment
        updateDraft { current in
            var current = current
            if case let .filter(id, title, emoticon, data) = current.filter {
                var data = data
                data.excludePeers.removeAll(where: { $0 == peerId })
                if let category = environment.category(for: peerId) {
                    if category == .excludeMuted {
                        data.excludeMuted = false
                    }
                    if category == .excludeRead {
                        data.excludeRead = false
                    }
                    if category == .excludeArchived {
                        data.excludeArchived = false
                    }
                }
                current.filter = .filter(id: id, title: title, emoticon: emoticon, data: data)
            }
            Self.applyDefaultTitleIfNeeded(&current)
            return current
        }
    }

    func setColor(_ color: Int32?) {
        updateDraft { current in
            var current = current
            if case let .filter(id, title, emoticon, data) = current.filter {
                var data = data
                data.color = color.flatMap { .init(rawValue: $0) }
                current.filter = .filter(id: id, title: title, emoticon: emoticon, data: data)
            }
            return current
        }
    }

    private func saveLocal(savedOnServer: Bool) {
        let filter = stateValue.with { $0.filter }
        _ = context.engine.peers.updateChatListFiltersInteractively({ filters in
            var filters = filters
            if let index = filters.firstIndex(where: { $0.sidebarId == filter.sidebarId }) {
                filters[index] = filter
            } else {
                filters.append(filter)
            }
            return filters
        }).start()
        if savedOnServer {
            updateDraft { current in
                var current = current
                current.isNew = false
                return current
            }
        }
    }

    private func replaceLink(_ link: ExportedChatFolderLink, with updated: ExportedChatFolderLink?) {
        updateDraft { current in
            var current = current
            current.creatingLink = false
            if let index = current.inviteLinks?.firstIndex(where: { $0.link == link.link }) {
                current.inviteLinks?.remove(at: index)
                if let updated = updated {
                    current.inviteLinks?.insert(updated, at: index)
                }
            }
            return current
        }
    }

    func createInviteLink(onError: @escaping (String) -> Void) {
        let snapshot = stateValue.with { $0 }
        guard let data = snapshot.filter.data, !snapshot.creatingLink else { return }
        updateDraft { current in
            var current = current
            current.creatingLink = true
            return current
        }
        let filter = snapshot.filter
        let signal: Signal<Never, RequestUpdateChatListFilterError>
        if snapshot.initialFilter == filter {
            signal = .complete()
        } else {
            signal = context.engine.peers.requestUpdateChatListFilter(id: filter.sidebarId, filter: filter) |> deliverOnMainQueue
        }
        let context = self.context
        let environment = self.environment
        actionsDisposable.add(signal.start(error: { [weak self] _ in
            self?.updateDraft { current in
                var current = current
                current.creatingLink = false
                return current
            }
            onError("generic")
        }, completed: { [weak self] in
            guard let self else { return }
            self.updateDraft { current in
                var current = current
                current.initialFilter = filter
                return current
            }
            self.saveLocal(savedOnServer: true)
            let folderLimits = shareFolderPremiumLimits(context: context, environment: environment, current: filter, links: self.stateValue.with { $0.inviteLinks })
            let canCreateLink: Signal<Bool, NoError> = context.account.postbox.transaction { transaction -> Bool in
                var peers: [Peer] = []
                for peerId in data.includePeers.peers {
                    if let peer = transaction.getPeer(peerId) {
                        peers.append(peer)
                    }
                }
                return !peers.filter({ environment.peerCanBeSharedInFolder($0) }).isEmpty
            } |> deliverOnMainQueue
            self.actionsDisposable.add((combineLatest(folderLimits, canCreateLink) |> deliverOnMainQueue).start(next: { [weak self] limits, canCreateLink in
                guard let self else { return }
                let updateLink: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void = { [weak self] link, updated in
                    self?.replaceLink(link, with: updated)
                }
                if canCreateLink {
                    if limits.limitInvites || limits.limitFilters {
                        if limits.limitFilters {
                            environment.showPremiumLimit(.sharedFolders)
                        } else if limits.limitInvites {
                            environment.showPremiumLimit(.sharedInvites)
                        }
                        self.updateDraft { current in
                            var current = current
                            current.creatingLink = false
                            return current
                        }
                        return
                    }
                    let makeUrl = context.engine.peers.exportChatFolder(filterId: filter.sidebarId, title: "", peerIds: data.includePeers.peers) |> deliverOnMainQueue
                    self.actionsDisposable.add(makeUrl.start(next: { [weak self] link in
                        guard let self else { return }
                        self.updateDraft { current in
                            var current = current
                            current.creatingLink = false
                            current.inviteLinks?.append(link)
                            var updatedData = data
                            updatedData.isShared = true
                            for peerId in link.peerIds.reversed() {
                                _ = updatedData.includePeers.addPeer(peerId)
                            }
                            let updatedFilter = current.filter.withUpdatedData(updatedData)
                            current.filter = updatedFilter
                            current.initialFilter = updatedFilter
                            return current
                        }
                        self.saveLocal(savedOnServer: false)
                        environment.openSharedFolderLink(filter: self.stateValue.with { $0.filter }, link: link, updated: updateLink)
                    }, error: { [weak self] error in
                        self?.updateDraft { current in
                            var current = current
                            current.creatingLink = false
                            return current
                        }
                        switch error {
                        case .limitExceeded:
                            environment.showPremiumLimit(.sharedInvites)
                        case .sharedFolderLimitExceeded:
                            environment.showPremiumLimit(.sharedFolders)
                        case .tooManyChannels:
                            environment.showInactiveChannels()
                        case .tooManyChannelsInAccount:
                            environment.showPremiumLimit(.channels)
                        case .someUserTooManyChannels:
                            onError("someUserTooMany")
                        case .generic:
                            onError("generic")
                        }
                    }))
                } else {
                    self.updateDraft { current in
                        var current = current
                        current.creatingLink = false
                        return current
                    }
                    environment.openSharedFolderLink(filter: filter, link: nil, updated: updateLink)
                }
            }))
        }))
    }

    func openInviteLink(url: String, onError: @escaping (String) -> Void) {
        let snapshot = stateValue.with { $0 }
        guard !snapshot.creatingLink, let link = snapshot.inviteLinks?.first(where: { $0.link == url }) else { return }
        let filter = snapshot.filter
        let signal: Signal<Never, RequestUpdateChatListFilterError>
        if snapshot.initialFilter == filter {
            signal = .complete()
        } else {
            updateDraft { current in
                var current = current
                current.linkSaving = link.link
                return current
            }
            signal = context.engine.peers.requestUpdateChatListFilter(id: filter.sidebarId, filter: filter) |> deliverOnMainQueue
        }
        let environment = self.environment
        actionsDisposable.add(signal.start(error: { [weak self] _ in
            self?.updateDraft { current in
                var current = current
                current.linkSaving = nil
                return current
            }
            onError("generic")
        }, completed: { [weak self] in
            guard let self else { return }
            self.updateDraft { current in
                var current = current
                current.linkSaving = nil
                current.initialFilter = filter
                return current
            }
            self.saveLocal(savedOnServer: true)
            environment.openSharedFolderLink(filter: filter, link: link, updated: { [weak self] original, updated in
                self?.replaceLink(original, with: updated)
            })
        }))
    }

    func deleteLink(url: String, completion: @escaping (Bool) -> Void) {
        let snapshot = stateValue.with { $0 }
        guard let index = snapshot.inviteLinks?.firstIndex(where: { $0.link == url }), let link = snapshot.inviteLinks?[index] else { return }
        updateDraft { current in
            var current = current
            if let currentIndex = current.inviteLinks?.firstIndex(of: link) {
                current.inviteLinks?.remove(at: currentIndex)
            }
            return current
        }
        let signal = context.engine.peers.deleteChatFolderLink(filterId: snapshot.filter.sidebarId, link: link) |> deliverOnMainQueue
        actionsDisposable.add(signal.start(error: { [weak self] _ in
            self?.updateDraft { current in
                var current = current
                if var list = current.inviteLinks {
                    list.insert(link, at: min(index, list.count))
                    current.inviteLinks = list
                }
                return current
            }
            completion(false)
        }, completed: {
            completion(true)
        }))
    }

    func save(completion: @escaping (String) -> Void) {
        let snapshot = stateValue.with { $0 }
        let filter = snapshot.filter
        if snapshot.initialFilter != filter {
            actionsDisposable.add(showModalProgress(signal: context.engine.peers.requestUpdateChatListFilter(id: filter.sidebarId, filter: filter), for: context.window).start(error: { _ in
                completion("error")
            }, completed: { [weak self] in
                self?.saveLocal(savedOnServer: true)
                completion("ok")
            }))
        } else {
            saveLocal(savedOnServer: false)
            completion("ok")
        }
    }
}

final class ChatListFilterImages: LoomImageSource {
    let avatars: any FeaturePeerAvatarSource
    private let environment: SidebarUIEnvironment
    private var cache: [String: CGImage] = [:]
    private var generation = 0
    private weak var presentation: TelegramPresentationTheme?

    init(account: Account, environment: SidebarUIEnvironment, fallback: LoomImageSource?) {
        self.avatars = FeaturePeerAvatars.make(account: account, fallback: fallback)
        self.environment = environment
    }

    func use(_ presentation: TelegramPresentationTheme) {
        guard presentation !== self.presentation else { return }
        self.presentation = presentation
        generation += 1
        cache.removeAll()
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("folderEditor:") || avatars.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("folderEditor:") && avatars.appliesTransforms(name)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        avatars.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !name.hasPrefix("folderEditor:") else { return loadImage(name, size: size, scale: scale, update: update) }
        return avatars.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("folderEditor:") else { return avatars.loadImage(name, size: size, scale: scale, update: update) }
        update(cache[name], false)
        return nil
    }

    func icon(_ icon: FolderIcon) -> String {
        let name = "folderEditor:icon:\(generation):\(icon.emoticon.iconName)"
        if cache[name] == nil {
            cache[name] = icon.icon(for: .settings, image: environment.folderImage)
        }
        return name
    }

    func colorSwatch(_ index: Int) -> (fill: String, ring: String) {
        let fillName = "folderEditor:fill:\(generation):\(index)"
        let ringName = "folderEditor:ring:\(generation):\(index)"
        let color = theme.colors.peerColors(index).bottom
        if cache[fillName] == nil {
            cache[fillName] = environment.colorImage(color, ring: false)
        }
        if cache[ringName] == nil {
            cache[ringName] = environment.colorImage(color, ring: true)
        }
        return (fillName, ringName)
    }
}
