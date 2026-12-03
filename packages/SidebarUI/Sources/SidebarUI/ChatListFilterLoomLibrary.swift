import AlertsUI
import FoundationUtils
import Cocoa
import HiddenChats
import InAppSettings
import InputDataUI
import InputTextView
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private let folderColorNames = ["Red", "Orange", "Violet", "Green", "Cyan", "Blue", "Pink"]

private struct FolderSelection {
    let filter: ChatListFilter
    let environment: SidebarUIEnvironment
    var data: ChatListFilterData? { filter.data }

    var additionIncludeItems: [Peer] {
        var items: [Peer] = []
        if data?.isShared == false {
            items.append(environment.categoryPeer(.contacts))
            items.append(environment.categoryPeer(.nonContacts))
            items.append(environment.categoryPeer(.groups))
            items.append(environment.categoryPeer(.channels))
            items.append(environment.categoryPeer(.bots))
        }
        return items
    }

    var includeCustom: [PeerId] {
        var items: [PeerId] = []
        if let data = data {
            if data.categories.contains(.contacts) {
                items.append(environment.categoryPeer(.contacts).id)
            }
            if data.categories.contains(.nonContacts) {
                items.append(environment.categoryPeer(.nonContacts).id)
            }
            if data.categories.contains(.groups) {
                items.append(environment.categoryPeer(.groups).id)
            }
            if data.categories.contains(.channels) {
                items.append(environment.categoryPeer(.channels).id)
            }
            if data.categories.contains(.bots) {
                items.append(environment.categoryPeer(.bots).id)
            }
        }
        return items
    }

    var excludeAllPeers: [PeerId] {
        var items: [PeerId] = []
        if let data = data {
            if data.excludeMuted {
                items.append(environment.categoryPeer(.excludeMuted).id)
            }
            if data.excludeRead {
                items.append(environment.categoryPeer(.excludeRead).id)
            }
            if data.excludeArchived {
                items.append(environment.categoryPeer(.excludeArchived).id)
            }
            items.append(contentsOf: data.excludePeers)
        }
        return items
    }

    var selectedIncludeItems: [Peer] {
        var items: [Peer] = []
        if case let .filter(_, _, _, data) = filter {
            if data.categories.contains(.contacts) {
                items.append(environment.categoryPeer(.contacts))
            }
            if data.categories.contains(.nonContacts) {
                items.append(environment.categoryPeer(.nonContacts))
            }
            if data.categories.contains(.groups) {
                items.append(environment.categoryPeer(.groups))
            }
            if data.categories.contains(.channels) {
                items.append(environment.categoryPeer(.channels))
            }
            if data.categories.contains(.bots) {
                items.append(environment.categoryPeer(.bots))
            }
        }
        return items
    }

    var additionExcludeItems: [Peer] {
        [
            environment.categoryPeer(.excludeMuted),
            environment.categoryPeer(.excludeRead),
            environment.categoryPeer(.excludeArchived),
        ]
    }

    var selectedExcludeItems: [Peer] {
        var items: [Peer] = []
        if case let .filter(_, _, _, data) = filter {
            if data.excludeMuted {
                items.append(environment.categoryPeer(.excludeMuted))
            }
            if data.excludeRead {
                items.append(environment.categoryPeer(.excludeRead))
            }
            if data.excludeArchived {
                items.append(environment.categoryPeer(.excludeArchived))
            }
        }
        return items
    }
}

enum ChatListFilterLoomLibrary {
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
        visibility: HiddenChatsVisibility,
        environment: SidebarUIEnvironment,
        images: ChatListFilterImages,
        changed: Bool = false
    ) -> Value {
        let maximumPeers = isPremium ? environment.limits.dialog_filters_chats_limit_premium : environment.limits.dialog_filters_chats_limit_default
        var fullInclude = includePeers
        var fullExclude = excludePeers
        let isShared = filter.data?.isShared ?? false
        let hasAddInclude: Bool
        let hasAddExclude: Bool
        let hasIncludePeers: Bool
        if case let .filter(_, _, _, data) = filter {
            if data.categories.contains(.groups) {
                fullInclude.insert(environment.categoryPeer(.groups), at: 0)
            }
            if data.categories.contains(.channels) {
                fullInclude.insert(environment.categoryPeer(.channels), at: 0)
            }
            if data.categories.contains(.contacts) {
                fullInclude.insert(environment.categoryPeer(.contacts), at: 0)
            }
            if data.categories.contains(.nonContacts) {
                fullInclude.insert(environment.categoryPeer(.nonContacts), at: 0)
            }
            if data.categories.contains(.bots) {
                fullInclude.insert(environment.categoryPeer(.bots), at: 0)
            }
            if data.excludeMuted {
                fullExclude.insert(environment.categoryPeer(.excludeMuted), at: 0)
            }
            if data.excludeRead {
                fullExclude.insert(environment.categoryPeer(.excludeRead), at: 0)
            }
            if data.excludeArchived {
                fullExclude.insert(environment.categoryPeer(.excludeArchived), at: 0)
            }
            hasAddInclude = data.includePeers.peers.count < maximumPeers || data.categories != .all
            hasAddExclude = data.excludePeers.count < maximumPeers || !data.excludeRead || !data.excludeMuted || !data.excludeArchived
            hasIncludePeers = !data.includePeers.peers.isEmpty
        } else {
            hasAddInclude = false
            hasAddExclude = false
            hasIncludePeers = false
        }
        images.avatars.update(fullInclude + fullExclude)
        let selection = FolderSelection(filter: filter, environment: environment)
        let palette = (0 ..< 7).map { theme.colors.peerColors($0).bottom }
        let colorIndex = filter.data?.color.map { abs(Int($0.rawValue)) % palette.count }
        let colorHex = colorIndex.map { palette[$0].hexString } ?? ""
        let swatches: [Value] = (0 ..< 7).map { index in
            let pair = images.colorSwatch(index)
            return .record([
                "index": .int(index),
                "name": .string(folderColorNames[index]),
                "fill": .string(pair.fill),
                "ring": .string(pair.ring),
            ])
        }
        let linkRecords: [Value] = (inviteLinks ?? []).map { link in
            .record([
                "slug": .string(link.slug),
                "url": .string(link.link),
                "title": .string(link.title),
                "chatCount": .int(link.peerIds.filter { visibility.allowsActivity(from: $0) }.count),
                "revoked": .bool(link.isRevoked),
            ])
        }
        func peerRecord(_ peer: Peer) -> Value {
            .record([
                "id": .string(String(peer.id.toInt64())),
                "title": .string(peer.displayTitle),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "category": .bool(environment.category(for: peer.id) != nil),
            ])
        }
        return .record([
            "ready": .bool(true),
            "isNew": .bool(isNew),
            "changed": .bool(changed),
            "isPremium": .bool(isPremium),
            "isShared": .bool(isShared),
            "isEmpty": .bool(filter.isEmpty),
            "isFullfilled": .bool(filter.isFullfilled),
            "hasAddInclude": .bool(hasAddInclude),
            "hasAddExclude": .bool(hasAddExclude),
            "hasIncludePeers": .bool(hasIncludePeers),
            "title": .string(filter.title),
            "titleEntities": LoomRichText.records(filter.entities),
            "titleSpans": ChatListFiltersLoomLibrary.spans(filter.title, filter.entities),
            "titleRevision": .int(titleRevision),
            "nameAnimation": .bool(nameAnimation),
            "icon": .string(images.icon(FolderIcon(filter))),
            "includePeers": .list(fullInclude.map(peerRecord)),
            "excludePeers": .list(fullExclude.map(peerRecord)),
            "includeCategoryIds": .list(selection.includeCustom.map { .string(String($0.toInt64())) }),
            "excludeAllIds": .list(selection.excludeAllPeers.map { .string(String($0.toInt64())) }),
            "color": colorIndex.map { .int($0) } ?? .null,
            "colorHex": .string(colorHex),
            "colors": .list(swatches),
            "inviteLinksLoaded": .bool(inviteLinks != nil),
            "inviteLinks": .list(linkRecords),
            "creatingLink": .bool(creatingLink),
            "linkSaving": .string(linkSaving ?? ""),
        ])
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
        let signal = combineLatest(queue: prepareQueue, appearanceSignal, statePromise.get(), HiddenChatsContext.context(for: context.account).visibility)
        |> mapToSignal { appearance, draft, visibility -> Signal<(Appearance, Draft, HiddenChatsVisibility, [Peer], [Peer]), NoError> in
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
        let updated = draft.filter.withUpdatedTitle(string: name, entities: [], enableAnimations: false)
        if updated != draft.filter {
            draft.filter = updated
            draft.titleRevision += 1
        }
    }

    func setTitle(_ text: String, entities: Value) {
        let parsed = LoomRichText.messageEntities(text, entities)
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
        let includeVisibility = HiddenChatsContext.context(for: context.account).current
        let defaultSelected = Set(data.includePeers.peers.filter { includeVisibility.allowsActivity(from: $0) } + selection.selectedIncludeItems.map { $0.id })
        environment.selectPeers(defaultSelectedIds: defaultSelected, categories: selection.additionIncludeItems, limit: Int(maximumPeers), limitReachedText: L.chatList.filterIncludeLimitReachedNew(Int(maximumPeers)), callback: { [weak self] peerIds in
            self?.updateDraft { current in
                var current = current
                let visibility = HiddenChatsContext.context(for: context.account).current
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
        let excludeVisibility = HiddenChatsContext.context(for: context.account).current
        let defaultSelected = Set(data.excludePeers.filter { excludeVisibility.allowsActivity(from: $0) } + selection.selectedExcludeItems.map { $0.id })
        environment.selectPeers(defaultSelectedIds: defaultSelected, categories: selection.additionExcludeItems, limit: Int(maximumPeers), limitReachedText: L.chatList.filterExcludeLimitReachedNew(Int(maximumPeers)), callback: { [weak self] peerIds in
            self?.updateDraft { current in
                var current = current
                let visibility = HiddenChatsContext.context(for: context.account).current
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
    let avatars: LoomPeerAvatars
    private let environment: SidebarUIEnvironment
    private var cache: [String: CGImage] = [:]
    private var generation = 0
    private weak var presentation: TelegramPresentationTheme?

    init(account: Account, environment: SidebarUIEnvironment, fallback: LoomImageSource?) {
        self.avatars = LoomPeerAvatars(account: account, fallback: fallback)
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
