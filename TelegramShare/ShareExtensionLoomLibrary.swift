import Cocoa
import ChatPermissions
import FoundationUtils
import LoomAppKit; import Colors
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramThemeShare
import TelegramUtilsShare
import LoomCore
import LoomUI
import LoomTelegram

private struct SEHiddenChatsSettings: Codable {
    let p: [Int64]?
}

private struct SEHiddenChatsAccountEntry: Codable {
    let u: Int64
    let s: SEHiddenChatsSettings
}

private struct SEHiddenChatsSharedData: Codable {
    let e: [SEHiddenChatsAccountEntry]?
}

private let seHiddenChatsKey = applicationSpecificPreferencesKey(1101)
private let seHiddenPeerIds = Atomic<Set<PeerId>>(value: Set())

private func seHiddenChats(context: AccountContext) -> Signal<Set<PeerId>, NoError> {
    let userId = context.account.peerId.toInt64()
    let legacy = context.account.postbox.preferencesView(keys: [seHiddenChatsKey]) |> map { view -> Set<PeerId> in
        let ids = view.values[seHiddenChatsKey]?.get(SEHiddenChatsSettings.self)?.p ?? []
        return Set(ids.map { PeerId($0) })
    }
    let shared = context.sharedContext.accountManager.sharedData(keys: [seHiddenChatsKey]) |> map { view -> Set<PeerId> in
        let entries = view.entries[seHiddenChatsKey]?.get(SEHiddenChatsSharedData.self)?.e ?? []
        let ids = entries.first(where: { $0.u == userId })?.s.p ?? []
        return Set(ids.map { PeerId($0) })
    }
    return combineLatest(legacy, shared) |> map { $0.union($1) } |> take(1) |> map { value in
        _ = seHiddenPeerIds.swap(value)
        return value
    }
}

private func seIsPeerVisible(_ peer: Peer, hidden: Set<PeerId>) -> Bool {
    guard !hidden.isEmpty else {
        return true
    }
    return !hidden.contains(peer.id) && !(peer.associatedPeerId.map { hidden.contains($0) } ?? false)
}

final class ShareExtensionImages: LoomImageSource {
    private final class PeerLoad {
        let peerId: PeerId
        let size: CGSize
        let scale: CGFloat
        let update: (CGImage?, Bool) -> Void
        let disposable = MetaDisposable()

        init(peerId: PeerId, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) {
            self.peerId = peerId
            self.size = size
            self.scale = scale
            self.update = update
        }

        deinit {
            disposable.dispose()
        }
    }

    private final class AccountLoad {
        let recordId: String
        let size: CGSize
        let scale: CGFloat
        let update: (CGImage?, Bool) -> Void
        let disposable = MetaDisposable()

        init(recordId: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) {
            self.recordId = recordId
            self.size = size
            self.scale = scale
            self.update = update
        }

        deinit {
            disposable.dispose()
        }
    }

    private static let peerPrefix = "peer:"
    private static let lookPrefix = "peerLook:"
    private static let accountPrefix = "account:"
    private static let topicGeneral = "topic:general"

    private let account: Account
    private var peers: [PeerId: Peer] = [:]
    private var accountEntries: [String: (account: Account, peer: Peer)] = [:]
    private var loads: [PeerId: [ObjectIdentifier: PeerLoad]] = [:]
    private var accountLoads: [String: [ObjectIdentifier: AccountLoad]] = [:]

    init(account: Account) {
        self.account = account
    }

    static func peerName(_ peerId: PeerId, accountPeerId: PeerId) -> String {
        if peerId.isAnonymousSavedMessages {
            return lookPrefix + "anonymous"
        }
        if peerId == accountPeerId {
            return lookPrefix + "saved"
        }
        return peerPrefix + String(peerId.toInt64())
    }

    static func accountName(_ id: String) -> String {
        accountPrefix + id
    }

    static var topicGeneralName: String {
        topicGeneral
    }

    func peer(_ peerId: PeerId) -> Peer? {
        peers[peerId]
    }

    func update(_ newPeers: [Peer]) {
        for peer in newPeers {
            let previous = peers[peer.id]
            peers[peer.id] = peer
            if let previous, previous.isEqual(peer) {
                continue
            }
            if let active = loads[peer.id] {
                for load in active.values {
                    startPeer(load)
                }
            }
        }
    }

    func updateAccounts(_ accounts: [AccountWithInfo]) {
        var next: [String: (account: Account, peer: Peer)] = [:]
        for info in accounts {
            let id = String(info.account.id.int64)
            next[id] = (info.account, info.peer)
        }
        accountEntries = next
        for (id, active) in accountLoads {
            for load in active.values {
                startAccount(load, id: id)
            }
        }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.peerPrefix)
            || name.hasPrefix(Self.lookPrefix)
            || name.hasPrefix(Self.accountPrefix)
            || name == Self.topicGeneral
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == Self.topicGeneral {
            update(shareNamedImage("Icon_Topic_General")?.precomposed(theme.chatList.badgeMutedBackgroundColor), false)
            return nil
        }
        if name.hasPrefix(Self.lookPrefix) {
            let look = name.dropFirst(Self.lookPrefix.count)
            let icon: CGImage
            let inset: CGFloat
            switch look {
            case "anonymous":
                icon = theme.icons[.chat_hidden_author]
                inset = 5
            case "saved":
                icon = theme.icons[.searchSaved]
                inset = 15
            case "replies":
                icon = theme.icons[.chat_replies_avatar]
                inset = 17
            default:
                return nil
            }
            let targetSize = size.width > 0 && size.height > 0 ? size : NSMakeSize(30, 30)
            let type: EmptyAvatartType = .icon(
                colors: theme.colors.peerColors(5),
                icon: icon,
                iconSize: icon.backingSize.aspectFitted(NSMakeSize(max(1, targetSize.width - inset), max(1, targetSize.height - inset))),
                cornerRadius: nil
            )
            let signal = Signal<(CGImage?, Bool), NoError>.single((renderEmptyPhoto(targetSize, type: type, bubble: false), false)) |> deliverOnImageDisplayQueue
            let disposable = signal.start(next: { image, animated in
                update(image, animated)
            })
            return LoomImageRequest { disposable.dispose() }
        }
        if name.hasPrefix(Self.accountPrefix) {
            let recordId = String(name.dropFirst(Self.accountPrefix.count))
            let load = AccountLoad(recordId: recordId, size: size, scale: scale, update: update)
            let objectId = ObjectIdentifier(load)
            accountLoads[recordId, default: [:]][objectId] = load
            startAccount(load, id: recordId)
            return LoomImageRequest { [weak self, weak load] in
                guard let load else { return }
                load.disposable.dispose()
                self?.accountLoads[load.recordId]?[objectId] = nil
                if self?.accountLoads[load.recordId]?.isEmpty == true {
                    self?.accountLoads[load.recordId] = nil
                }
            }
        }
        guard name.hasPrefix(Self.peerPrefix),
              let raw = Int64(name.dropFirst(Self.peerPrefix.count)) else {
            return nil
        }
        let peerId = PeerId(raw)
        let load = PeerLoad(peerId: peerId, size: size, scale: scale, update: update)
        let objectId = ObjectIdentifier(load)
        loads[peerId, default: [:]][objectId] = load
        startPeer(load)
        return LoomImageRequest { [weak self, weak load] in
            guard let load else { return }
            load.disposable.dispose()
            self?.loads[load.peerId]?[objectId] = nil
            if self?.loads[load.peerId]?.isEmpty == true {
                self?.loads[load.peerId] = nil
            }
        }
    }

    private func startPeer(_ load: PeerLoad) {
        guard let peer = peers[load.peerId] else {
            load.disposable.set(nil)
            load.update(nil, false)
            return
        }
        let update = load.update
        let main = peer.isMonoForum ? (peer as? TelegramChannel)?.linkedMonoforumId.flatMap { peers[$0] } : nil
        let targetSize = load.size.width > 0 && load.size.height > 0 ? load.size : NSMakeSize(30, 30)
        let signal = Self.avatarSignal(peer: peer, main: main, account: account, size: targetSize, scale: load.scale, font: .avatar(.text)) |> deliverOnImageDisplayQueue
        load.disposable.set(signal.start(next: { image, animated in
            update(image, animated)
        }))
    }

    private func startAccount(_ load: AccountLoad, id: String) {
        guard let entry = accountEntries[id] else {
            load.disposable.set(nil)
            load.update(nil, false)
            return
        }
        let update = load.update
        let targetSize = load.size.width > 0 && load.size.height > 0 ? load.size : NSMakeSize(30, 30)
        let font: NSFont = targetSize.width <= 22 ? .avatar(8) : .avatar(12)
        let signal = Self.avatarSignal(peer: entry.peer, main: nil, account: entry.account, size: targetSize, scale: load.scale, font: font) |> deliverOnImageDisplayQueue
        load.disposable.set(signal.start(next: { image, animated in
            update(image, animated)
        }))
    }

    private static func avatarSignal(peer: Peer, main: Peer?, account: Account, size: CGSize, scale: CGFloat, font: NSFont) -> Signal<(CGImage?, Bool), NoError> {
        if let emptyAvatar = peer.emptyAvatar {
            return .single((renderEmptyPhoto(size, type: emptyAvatar, bubble: false), false))
        }
        if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
            let icon = theme.icons[.deletedAccount]
            let index = Int(abs(peer.id.id._internalGetInt64Value() % 7))
            let type: EmptyAvatartType = .icon(
                colors: theme.colors.peerColors(index),
                icon: icon,
                iconSize: icon.backingSize.aspectFitted(NSMakeSize(max(1, min(50, size.width - 20)), max(1, min(50, size.height - 20)))),
                cornerRadius: nil
            )
            return .single((renderEmptyPhoto(size, type: type, bubble: peer.isMonoForum), false))
        }
        let isForum = peer.isForumOrMonoForum || peer is TelegramCommunity
        let look = main ?? peer
        let representation = look.smallProfileImage
        let photo: PeerPhoto = .peer(peer, representation, look.namePeerColor, peerDisplayLetters(look), nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: font, synchronousLoad: false, disableForum: !isForum)
    }
}

private final class ShareExtensionTopicMediaControl: LoomNativeControl {
    private let playerView = SE_LottiePlayerView(frame: NSMakeRect(0, 0, 24, 24))
    private let resolveDisposable = MetaDisposable()
    private let dataDisposable = MetaDisposable()

    var view: NSView { playerView }

    init(fileId: Int64, context: AccountContext) {
        let size = NSMakeSize(24, 24)
        let resolve = context.engine.stickers.resolveInlineStickers(fileIds: [fileId]) |> map { $0.first?.value } |> deliverOnMainQueue
        resolveDisposable.set(resolve.start(next: { [weak self] file in
            guard let self, let file else { return }
            let resourceSignal = context.account.postbox.mediaBox.resourceData(file.resource, attemptSynchronously: false)
                |> map { resourceData -> Data? in
                    if resourceData.complete, file.mimeType != "video/webm", let data = resourceData.read() {
                        return data
                    }
                    return nil
                }
                |> deliverOnMainQueue
            self.dataDisposable.set(resourceSignal.start(next: { [weak self] data in
                guard let self else { return }
                if let data {
                    let type: SE_LottieAnimationType = file.mimeType == "image/webp" ? .webp : .lottie
                    let animation = SE_LottieAnimation(
                        compressed: data,
                        key: SE_LottieAnimationEntryKey(key: .media(file.id), size: size),
                        type: type,
                        playPolicy: .playCount(2),
                        maximumFps: 30,
                        colors: [],
                        postbox: context.account.postbox,
                        metalSupport: false
                    )
                    self.playerView.set(animation)
                } else {
                    self.playerView.set(nil)
                }
            }))
        }))
    }

    var followsAncestorOpacity: Bool { true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    deinit {
        resolveDisposable.dispose()
        dataDisposable.dispose()
    }
}

final class ShareExtensionCommentControl: LoomNativeControl {
    let textView: SE_UITextView
    private var appliedThemeIdentity: Int?
    private(set) var commentText: String = ""
    var onHeightChange: (() -> Void)?
    var onReturn: (() -> Bool)?

    var view: NSView { textView }

    init() {
        let tv = SE_UITextView(frame: NSMakeRect(0, 0, 240, 50))
        tv.interactions.max_height = 180
        tv.interactions.min_height = 50
        tv.placeholder = L.previewSender.commentPlaceholder
        tv.inputTheme = theme.inputTheme
        self.textView = tv

        tv.interactions.inputDidUpdate = { [weak self] state in
            guard let self else { return }
            self.commentText = state.string
            self.textView.layoutText(transition: .animated(duration: 0.2, curve: .easeOut))
            self.onHeightChange?()
        }
        tv.interactions.processEnter = { [weak self] _ in
            return self?.onReturn?() ?? false
        }
        tv.interactions.processPaste = { _ in
            return false
        }
        tv.interactions.processAttriburedCopy = { _ in
            return false
        }
    }

    func measure(maxWidth: CGFloat) -> CGSize {
        let width = maxWidth.isFinite && maxWidth > 0 ? maxWidth : 240
        let rawHeight = textView.height(for: width)
        let clamped = min(max(rawHeight, textView.min_height), textView.max_height)
        return CGSize(width: width, height: clamped)
    }

    var followsAncestorOpacity: Bool { true }

    func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        if appliedThemeIdentity != loomTheme.identity {
            appliedThemeIdentity = loomTheme.identity
            textView.inputTheme = theme.inputTheme
        }
    }
}

private struct ShareRow: LoomEncodableRecord {
    var id, peerId, title: String
    var kind = "peer"
    var avatar = ""
    var threadId: String?
    var topicMedia: String?
    var iconColor: Int32?
    var isSaved = false
    var isCommunity = false
    var isForum = false
    var isMonoforum = false
}

private struct ShareItems: LoomEncodableRecord {
    var ready = true
    var loading = false
    var mode = "chats"
    var id = ""
    var query = ""
    var title = ""
    var saved: ShareRow?
    var rows: [ShareRow] = []
    var communityChildren: [String: [String]]
}

final class ShareExtensionLoomLibrary {
    private let share: ShareObject
    private let context: AccountContext
    let images: ShareExtensionImages
    let commentControl: ShareExtensionCommentControl
    weak var loomView: LoomView?
    private let onReady: () -> Void

    private var filtersById: [Int32: ChatListFilter] = [ChatListFilter.allChats.id: .allChats]
    private var accountRecordIds: [String: AccountRecordId] = [:]
    private let inSearchSelected: Atomic<[PeerId]> = Atomic(value: [])
    private var communityChildren: [String: [String]] = [:]
    private var cachedCommunityPeers: [PeerId: [Peer]] = [:]
    private var cachedForumTopics: [String: [EngineChatList.Item]] = [:]
    private var selectedPeerIds: [PeerId] = []
    private var readyDelivered = false

    init(share: ShareObject, onReady: @escaping () -> Void) {
        self.share = share
        self.context = share.context
        self.images = ShareExtensionImages(account: share.context.account)
        self.commentControl = ShareExtensionCommentControl()
        self.onReady = onReady

        self.commentControl.onHeightChange = { [weak self] in
            self?.loomView?.invalidateMedia { $0 == "shareExt:comment" }
        }
        self.commentControl.onReturn = { [weak self] in
            guard let self, !self.selectedPeerIds.isEmpty else {
                return false
            }
            _ = self.loomView?.handle("returnPressed")
            return true
        }
    }

    func makeMediaFactory() -> LoomNativeControlFactory {
        return { [weak self] element, _ in
            guard let self else { return nil }
            let source = element.style.image
            if source == "shareExt:comment" {
                return self.commentControl
            }
            let topicPrefix = "shareExt:topic:"
            if source.hasPrefix(topicPrefix) {
                return Int64(source.dropFirst(topicPrefix.count)).map { ShareExtensionTopicMediaControl(fileId: $0, context: self.context) }
            }
            return nil
        }
    }

    func makeMediaMeasure() -> LoomNativeControlMeasure {
        return { [weak self] element, maxWidth in
            guard let self, element.style.image == "shareExt:comment" else {
                return nil
            }
            return self.commentControl.measure(maxWidth: maxWidth)
        }
    }

    func makeLibraries() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.shareExtension]).merged(with: .standard)

        libraries.bind.shareExtension.accounts { [weak self] emit in
            self?.subscribeAccounts(emit.update) ?? {}
        }
        libraries.bind.shareExtension.folders { [weak self] emit in
            self?.subscribeFolders(emit.update) ?? {}
        }
        libraries.bind.shareExtension.items { [weak self] mode, id, query, emit in
            guard let self else { return {} }
            if let view = emit.call.origin as? LoomView {
                self.loomView = view
            }
            return self.subscribeItems(mode: mode, id: id, query: query, emit: emit)
        }
        libraries.bind.shareExtension.trackSearchSelection { [weak self] peerId, _ in
            _ = self?.inSearchSelected.modify { current in
                [PeerId(peerId)] + current.filter { $0 != PeerId(peerId) }
            }
        }
        libraries.bind.shareExtension.selectionChanged { [weak self] peerIds, threadIds, _ in
            self?.updateSelection(peerIds, threadIds: threadIds)
        }
        libraries.bind.shareExtension.send { [weak self] peerIds, threadIds, _ in
            guard let self, let view = self.loomView?.superview, !peerIds.isEmpty else { return }
            self.updateSelection(peerIds, threadIds: threadIds)
            self.share.perform(to: self.selectedPeerIds, view: view, comment: self.commentControl.commentText)
        }
        libraries.bind.shareExtension.cancel { [weak self] _ in
            self?.share.cancel()
        }
        libraries.bind.shareExtension.switchAccount { [weak self] accountId, _ in
            guard let self, let recordId = self.accountRecordIds[accountId] else { return }
            self.context.sharedContext.switchToAccount(id: recordId, action: nil)
        }
        libraries.bind.shareExtension.scrollTop { [weak self] call in
            let view = (call.origin as? LoomView) ?? self?.loomView
            if let view, let scroll = view.element(id: "listScroll") ?? view.firstScroll(), scroll.scrollOffset.y != 0 {
                view.scroll(scroll, by: -scroll.scrollOffset.y)
            }
        }
        libraries.bind.shareExtension.clearSearchField { [weak self] animated, call in
            let view = (call.origin as? LoomView) ?? self?.loomView
            if let view, let element = view.element(id: "search") {
                view.searchField(for: element)?.cancel(animated)
            }
        }
        libraries.bind.shareExtension.ready { [weak self] _ in
            guard let self, !self.readyDelivered else { return }
            self.readyDelivered = true
            self.onReady()
        }

        return libraries
    }

    private func updateSelection(_ peerIds: [Int64], threadIds: LoomRecord) {
        selectedPeerIds = peerIds.map { PeerId($0) }
        share.threadIds = threadIds.reduce(into: [:]) { result, entry in
            if let peerId = Int64(entry.key), let threadId = Int64(loomArgument: entry.value) {
                result[PeerId(peerId)] = Int32(clamping: threadId)
            }
        }
    }

    private func subscribeAccounts(_ update: @escaping (Value) -> Void) -> () -> Void {
        let signal = context.sharedContext.activeAccountsWithInfo |> deliverOnMainQueue
        let disposable = signal.start(next: { [weak self] result in
            guard let self else { return }
            self.images.updateAccounts(result.accounts)
            var recordIds: [String: AccountRecordId] = [:]
            let primaryId = result.primary.map { String($0.int64) } ?? ""
            var primaryTitle = ""
            let list: [Value] = result.accounts.map { info in
                let id = String(info.account.id.int64)
                recordIds[id] = info.account.id
                let isSelected = info.account.id == result.primary
                if isSelected {
                    primaryTitle = info.peer.displayTitle
                }
                return .record([
                    "id": .string(id),
                    "title": .string(info.peer.displayTitle),
                    "avatar": .string(ShareExtensionImages.accountName(id)),
                    "selected": .bool(isSelected),
                ])
            }
            self.accountRecordIds = recordIds
            update(.record([
                "primary": .string(primaryId),
                "avatar": .string(primaryId.isEmpty ? "" : ShareExtensionImages.accountName(primaryId)),
                "title": .string(primaryTitle),
                "accounts": .list(list),
            ]))
        })
        return { disposable.dispose() }
    }

    private func subscribeFolders(_ update: @escaping (Value) -> Void) -> () -> Void {
        let signal = chatListFilterPreferences(engine: context.engine) |> deliverOnMainQueue
        let disposable = signal.start(next: { [weak self] filters in
            guard let self else { return }
            var map: [Int32: ChatListFilter] = [:]
            let records: [Value] = filters.list.map { tab in
                map[tab.id] = tab
                return .record([
                    "id": .int(Int(tab.id)),
                    "title": .string(tab.title),
                ])
            }
            if map[ChatListFilter.allChats.id] == nil {
                map[ChatListFilter.allChats.id] = .allChats
            }
            self.filtersById = map
            update(.record([
                "ready": .bool(true),
                "folders": .list(records),
                "defaultId": .int(Int(ChatListFilter.allChats.id)),
            ]))
        })
        return { disposable.dispose() }
    }

    private func subscribeItems(mode: String, id: Int64, query: String, emit: LoomEmit) -> () -> Void {
        if mode == "forum" || mode == "monoforum" {
            return subscribeForumTopics(peerId: PeerId(id), mode: mode, query: query, emit: emit)
        }
        cachedForumTopics.removeAll()
        if mode == "community" {
            return subscribeCommunityChats(peerId: PeerId(id), query: query, emit: emit)
        }
        cachedCommunityPeers.removeAll()
        if mode == "search" {
            return subscribeSearch(query: query, emit: emit)
        }
        return subscribeChatList(folderId: Int32(clamping: id), emit: emit)
    }

    private func subscribeChatList(folderId: Int32, emit: LoomEmit) -> () -> Void {
        let filter = filtersById[folderId] ?? .allChats
        let context = self.context
        let account = context.account
        let inSearchSelected = self.inSearchSelected

        let signal = seHiddenChats(context: context)
            |> mapToSignal { hidden -> Signal<(Set<PeerId>, EngineChatList, Peer), NoError> in
                combineLatest(
                    chatListViewForLocation(chatListLocation: .chatList(groupId: .root), location: .Initial(100, nil), filter: filter, account: account) |> take(1),
                    account.postbox.loadedPeerWithId(account.peerId)
                )
                |> map { view, mainPeer in
                    (hidden, view.list, mainPeer)
                }
            }
            |> deliverOnMainQueue

        let disposable = signal.start(next: { [weak self] hidden, chatList, mainPeer in
            guard let self else { return }
            let fromSearch = inSearchSelected.with { $0 }
            let fromSetIds = Set(fromSearch)
            var fromPeers: [PeerId: Peer] = [:]
            var contains: Set<PeerId> = Set()
            var entries: [(peer: Peer, index: ChatListIndex)] = []

            for item in chatList.items {
                if let peer = item.renderedPeer.chatMainPeer?._asPeer() {
                    if !fromSetIds.contains(peer.id), !contains.contains(peer.id) {
                        if peer.canSendMessage(false) {
                            entries.append((peer, item.chatListIndex))
                            contains.insert(peer.id)
                        }
                    } else if peer.canSendMessage(false) {
                        fromPeers[peer.id] = peer
                    }
                }
            }

            var i: Int32 = Int32.max
            for peerId in fromSearch {
                if let peer = fromPeers[peerId], !contains.contains(peer.id) {
                    let index = MessageIndex(id: MessageId(peerId: peer.id, namespace: 1, id: i), timestamp: i)
                    entries.append((peer, ChatListIndex(pinningIndex: nil, messageIndex: index)))
                    contains.insert(peer.id)
                }
                i -= 1
            }

            let visible = entries
                .filter { seIsPeerVisible($0.peer, hidden: hidden) }
                .sorted { $0.index > $1.index }

            let saved = filter == .allChats && seIsPeerVisible(mainPeer, hidden: hidden) ? mainPeer : nil
            emit(ShareItems(saved: saved.map(self.peerRow), rows: visible.map { self.peerRow($0.peer) }, communityChildren: self.communityChildren))
        })
        return { disposable.dispose() }
    }

    private func subscribeSearch(query: String, emit: LoomEmit) -> () -> Void {
        let context = self.context
        let account = context.account
        let lower = query.lowercased()

        let peersSignal: Signal<[Peer], NoError>
        if query.isEmpty {
            peersSignal = context.engine.peers.recentPeers()
                |> map { recent -> [Peer] in
                    switch recent {
                    case .disabled:
                        return []
                    case let .peers(peers):
                        return peers
                    }
                }
                |> deliverOn(prepareQueue)
        } else {
            let foundLocal = account.postbox.searchPeers(query: lower) |> map { $0.compactMap { $0.chatMainPeer } }
            let foundRemote: Signal<[Peer], NoError> = .single([]) |> then(
                context.engine.contacts.searchRemotePeers(query: lower) |> map { $0.map { $0.peer._asPeer() } + $1.map { $0.peer._asPeer() } }
            )
            peersSignal = combineLatest(foundLocal, foundRemote) |> map { $0 + $1 }
        }

        let signal = combineLatest(
            seHiddenChats(context: context),
            account.postbox.loadedPeerWithId(account.peerId),
            peersSignal
        ) |> deliverOnMainQueue

        let disposable = signal.start(next: { [weak self] hidden, mainPeer, peers in
            guard let self else { return }
            var contains: Set<PeerId> = Set()
            let results = peers.filter { peer in
                peer.canSendMessage(false) && seIsPeerVisible(peer, hidden: hidden) && contains.insert(peer.id).inserted
            }
            let saved = seIsPeerVisible(mainPeer, hidden: hidden) ? mainPeer : nil
            emit(ShareItems(mode: "search", query: query, saved: saved.map(self.peerRow), rows: results.map(self.peerRow), communityChildren: self.communityChildren))
        })
        return { disposable.dispose() }
    }

    private func subscribeCommunityChats(peerId: PeerId, query: String, emit: LoomEmit) -> () -> Void {
        let id = String(peerId.toInt64())
        let deliver: ([Peer]) -> Void = { [weak self] allowed in
            guard let self else { return }
            self.communityChildren[id] = allowed.map { String($0.id.toInt64()) }
            let lower = query.lowercased()
            let filtered = query.isEmpty ? allowed : allowed.filter { $0.displayTitle.lowercased().contains(lower) }
            emit(ShareItems(mode: "community", id: id, query: query, title: self.images.peer(peerId)?.displayTitle ?? "", rows: filtered.map(self.peerRow), communityChildren: self.communityChildren))
        }

        if let cached = cachedCommunityPeers[peerId] {
            deliver(cached)
            return {}
        }

        emit(ShareItems(loading: true, communityChildren: communityChildren))
        let context = self.context
        context.account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)

        let linkedPeerIds: Signal<[PeerId], NoError> = context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)
        )
        |> mapToSignal { cachedData -> Signal<[PeerId], NoError> in
            guard let cachedData = cachedData as? CachedCommunityData else {
                return .never()
            }
            return .single(cachedData.linkedPeers.compactMap { $0.peerId == peerId ? nil : $0.peerId })
        }
        |> distinctUntilChanged

        let childPeers: Signal<[Peer], NoError> = linkedPeerIds
        |> mapToSignal { peerIds -> Signal<[Peer], NoError> in
            if peerIds.isEmpty {
                return .single([])
            }
            return context.engine.data.subscribe(
                EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })
            )
            |> map { peers -> [Peer] in
                peerIds.compactMap { id in
                    (peers[id] ?? nil)?._asPeer()
                }
            }
        }
        |> take(1)
        |> deliverOnMainQueue

        let disposable = childPeers.start(next: { [weak self] peers in
            guard let self else { return }
            let hidden = seHiddenPeerIds.with { $0 }
            let allowed = peers.filter { !$0.isCommunity && $0.canSendMessage(false) && seIsPeerVisible($0, hidden: hidden) }
            self.cachedCommunityPeers[peerId] = allowed
            deliver(allowed)
        })
        return { disposable.dispose() }
    }

    private func subscribeForumTopics(peerId: PeerId, mode: String, query: String, emit: LoomEmit) -> () -> Void {
        let id = String(peerId.toInt64())
        let forumToken = id + "_" + mode
        let deliver: ([EngineChatList.Item]) -> Void = { [weak self] allItems in
            guard let self else { return }
            let lower = query.lowercased()
            let items: [EngineChatList.Item]
            if query.isEmpty {
                items = allItems
            } else {
                items = allItems.filter { item in
                    let title = item.threadData?.info.title ?? item.renderedPeer.chatMainPeer?._asPeer().displayTitle ?? ""
                    return title.lowercased().contains(lower)
                }
            }
            let rows = items.map { item -> ShareRow in
                let threadId: Int64
                switch item.id {
                case let .forum(id):
                    threadId = id
                case let .chatList(pid):
                    threadId = pid.toInt64()
                }
                let peer = item.renderedPeer.chatMainPeer?._asPeer()
                var row = ShareRow(id: "topic:" + String(threadId), peerId: id, title: peer?.displayTitle ?? "", kind: "topic", threadId: String(threadId))
                if let info = item.threadData?.info {
                    row.title = info.title
                    row.iconColor = info.iconColor
                    row.topicMedia = info.icon.map { "shareExt:topic:" + String($0) }
                    row.avatar = info.icon == nil && threadId == 1 ? ShareExtensionImages.topicGeneralName : ""
                } else if let peer {
                    self.images.update([peer])
                    row.avatar = ShareExtensionImages.peerName(peer.id, accountPeerId: self.context.account.peerId)
                }
                return row
            }
            emit(ShareItems(mode: mode, id: id, query: query, title: self.images.peer(peerId)?.displayTitle ?? "", rows: rows, communityChildren: self.communityChildren))
        }

        if let cached = cachedForumTopics[forumToken] {
            deliver(cached)
            return {}
        }

        emit(ShareItems(loading: true, communityChildren: communityChildren))
        let context = self.context
        let signal = chatListViewForLocation(
            chatListLocation: mode == "monoforum" ? .savedMessagesChats(peerId: peerId) : .forum(peerId: peerId),
            location: .Initial(100, nil),
            filter: nil,
            account: context.account
        )
        |> filter { !$0.list.isLoading }
        |> take(1)
        |> map { updateView -> [EngineChatList.Item] in
            updateView.list.items.reversed().filter {
                $0.renderedPeer.peer?._asPeer().canSendMessage(true, threadData: $0.threadData) ?? true
            }
        }
        |> deliverOnMainQueue

        let disposable = signal.start(next: { [weak self] allItems in
            guard let self else { return }
            self.cachedForumTopics[forumToken] = allItems
            deliver(allItems)
        })
        return { disposable.dispose() }
    }

    private func peerRow(_ peer: Peer) -> ShareRow {
        images.update([peer])
        let id = String(peer.id.toInt64())
        return ShareRow(
            id: "peer:" + id,
            peerId: id,
            title: peer.displayTitle,
            avatar: ShareExtensionImages.peerName(peer.id, accountPeerId: context.account.peerId),
            isSaved: peer.id == context.account.peerId,
            isCommunity: peer.isCommunity,
            isForum: peer.isForumOrMonoForum,
            isMonoforum: peer.isMonoForum
        )
    }
}
