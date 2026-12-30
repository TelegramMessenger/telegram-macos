import Foundation
import FoundationUtils
import FeatureNavigation
import HiddenChats
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramUtils

final class DialogAvatars: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol, savedOrder = MetaDisposable()
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }
    deinit { savedOrder.dispose() }
    func bind(_ screen: inout LoomScreenConfiguration) { screen.images = ChatListLoomRows.dialogAvatars(context) }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let context = self.context, account = context.account
        if case let .discovery(query, accounts) = read.fields { return (discover(query, accounts: accounts, call) |> deliverOnMainQueue).start(next: emit).dispose }
        if case let .topics(request) = read.fields { return (topics(request) |> deliverOnMainQueue).start(next: emit).dispose }
        if case let .savedSearch(query) = read.fields {
            guard !query.isEmpty else { emit(LoomAppDataUpdate(["query": "", "items": []])); return {} }
            return (combineLatest(context.engine.messages.searchLocalSavedMessagesPeers(peerId: account.peerId, query: query, indexNameMapping: [:]), HiddenChatsContext.context(for: account).visibility) |> deliverOnMainQueue).start(next: { peers, visibility in
                let visible = peers.filter { visibility.isVisible($0.id) }
                emit(LoomAppDataUpdate(["query": .string(query), "items": .list(visible.map { LoomAppDataInviteRecords.peerName($0, id: $0.id.toInt64(), avatar: $0.id.avatarName) })], native: visible.map { $0._asPeer() }))
            }).dispose
        }
        guard case .savedDialogs = read.fields else { return nil }
        let dialogs = chatListViewForLocation(chatListLocation: .savedMessagesChats(peerId: account.peerId), location: .Initial(0, nil), filter: nil, account: account)
        let updates = combineLatest(dialogs, HiddenChatsContext.context(for: account).visibility) |> deliverOnPrepareQueue |> map { update, visibility -> LoomAppDataUpdate in
            let list = visibility.apply(to: update.list)
            let rows = list.items.map { item -> Value in
                .record(ChatListRowItem.dialogFields(peer: item.renderedPeer.peer?._asPeer(), peerId: item.renderedPeer.peerId, messages: item.messages.map { $0._asMessage() }, renderedPeer: item.renderedPeer, pinned: item.chatListIndex.pinningIndex != nil, muted: item.isMuted, context: context))
            }
            let peers = list.items.compactMap { $0.renderedPeer.peer?._asPeer() }
            return LoomAppDataUpdate(["ready": true, "items": .list(rows), "accountPeerId": .peerKey(account.peerId), "privateSpace": .bool(visibility.isPrivate), "clock": ChatListRowItem.dialogClock], native: peers)
        }
        return (updates |> deliverOnMainQueue).start(next: emit).dispose
    }

    private func discover(_ query: String, accounts: Bool, _ call: LoomCall) -> AppDataSignal {
        let account = context.account, engine = context.engine, visibility = HiddenChatsContext.context(for: account).visibility
        let blocked = accounts && context.premiumIsBlocked, saved = LoomPeerAvatars.savedLookName(account.peerId, accountPeerId: account.peerId)
        func row(_ peer: EngineRawPeer, target: EnginePeer.Id? = nil, owner: Account? = nil, primary: Bool = false) -> Value {
            let owner = owner ?? account, isSelf = owner.peerId == peer.id
            return .record(LoomPeerRecord.marks(peer).merging(["id": .string(String((target ?? peer.id).toInt64())), "peerId": .peerKey(peer.id), "account": .string(String(owner.id.int64)),
                    "primary": .bool(primary), "secret": .bool(target != nil), "title": .string(peer.displayTitle),
                    "forum": .bool((peer as? TelegramChannel)?.flags.contains(.isForum) == true), "isSelf": .bool(isSelf),
                    "avatar": .string(peer.id.avatarName), "savedAvatar": .string(isSelf ? saved : ""), "premium": .bool(peer.isPremium)]))
        }
        func answer(_ rows: [Value], _ peers: [EngineRawPeer] = [], recent: [Value] = [], me: Value = .null, complete: Bool = true) -> LoomAppDataUpdate {
            LoomAppDataUpdate(["ready": true, "query": .string(query), "complete": .bool(complete), "accountsLimit": .int(normalAccountsLimit), "premiumBlocked": .bool(blocked),
                               "recent": .list(recent), "peers": .list(rows), "me": me], native: peers)
        }
        if accounts {
            return context.sharedContext.activeAccountsWithInfo |> take(1) |> deliverOnMainQueue |> map { primary, accounts in
                let avatars = LoomPeerAvatars.source(call, account: account)
                accounts.forEach { avatars?.updateAccount($0.account, peer: $0.peer) }
                return answer(accounts.map { row($0.peer, owner: $0.account, primary: $0.account.id == primary) })
            }
        }
        if query.isEmpty {
            func lookup(_ ids: [EnginePeer.Id]) -> Signal<[EnginePeer.Id: EnginePeer], NoError> {
                engine.data.get(EngineDataMap(ids.map { EngineItem.Peer.Peer(id: $0) })) |> map { $0.compactMapValues { $0 } }
            }
            return combineLatest(visibility, engine.peers.recentPeers() |> take(1), context.recentlyUserPeerIds |> take(1)) |> mapToSignal { visibility, frequent, opened in
                let ids = opened.prefix(3).filter { visibility.allowsActivity(from: $0) }
                return lookup(ids) |> mapToSignal { chats in
                    lookup(ids.compactMap { (chats[$0]?._asPeer() as? TelegramSecretChat)?.associatedPeerId }) |> map { users in
                        var peers: [EngineRawPeer] = []
                        if case let .peers(list) = frequent { peers = list.filter { visibility.allowsActivity(from: $0.id) } }
                        let rows = peers.map { row($0) }
                        let recent = ids.compactMap { id -> Value? in
                            guard let chat = chats[id]?._asPeer() else { return nil }
                            let secret = chat as? TelegramSecretChat
                            guard let peer = secret == nil ? chat : secret?.associatedPeerId.flatMap({ users[$0]?._asPeer() }) else { return nil }
                            peers.append(peer)
                            return row(peer, target: secret == nil ? nil : id)
                        }
                        return answer(rows, peers, recent: recent)
                    }
                }
            }
        }
        let remote = Signal<([EnginePeer], Bool), NoError>.single(([], false)) |> then(engine.contacts.searchRemotePeers(query: query.lowercased()) |> map { (($0 + $1).map(\.peer), true) })
        var username = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if username.hasPrefix("@") { username.removeFirst() }
        return combineLatest(engine.contacts.searchTypedPeers(query), remote, engine.data.storedPeer(account.peerId), visibility) |> map { matches, remote, me, visibility in
            let local = matches.compactMap { $0.chatMainPeer?._asPeer() }.filter { !($0 is TelegramSecretChat) }, global = remote.0.map { $0._asPeer() }
            let strangers = global.filter { !visibility.isPrivate && visibility.hiddenPeerIds.contains($0.id) && username.count >= 4 && EnginePeer($0).addressName?.lowercased().hasPrefix(username) == true }
            let peers = (local + global).filter { visibility.allowsActivity(from: $0.id) } + strangers, me = me?._asPeer()
            return answer(peers.map { row($0) }, peers + [me].compactMap { $0 }, me: me.map { row($0) } ?? .null, complete: remote.1)
        }
    }

    private func topics(_ request: LoomRecord) -> AppDataSignal {
        let peer = request["peer"] ?? "", generation = request["generation"] ?? 0
        guard let id = EnginePeer.Id(loomArgument: peer) else { return .single(LoomAppDataUpdate(["peer": "", "generation": generation, "ready": false, "items": []])) }
        let topics = chatListViewForLocation(chatListLocation: .forum(peerId: id), location: .Initial(100, nil), filter: nil, account: context.account) |> map(\.list) |> filter { !$0.isLoading } |> take(1)
        return combineLatest(topics, HiddenChatsContext.context(for: context.account).visibility) |> map { list, visibility -> LoomAppDataUpdate in
            var files: [TelegramMediaFile] = [], peers: [EngineRawPeer] = []
            let items = !visibility.allowsActivity(from: id) ? [] : list.items.compactMap { item -> Value? in
                let thread = LoomAppDataAccountBackend.topicId(item)
                var icon = "", image = "", title = ""
                if let info = item.threadData?.info {
                    title = info.title
                    if let fileId = info.icon { icon = "emoji:\(fileId)" } else {
                        let file = TopicIcon.file(title: title, iconColor: info.iconColor, isGeneral: thread == 1)
                        files.append(file)
                        icon = file.stickerName + ":inline"
                    }
                } else if let peer = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer() {
                    guard visibility.allowsActivity(from: peer.id) else { return nil }
                    peers.append(peer)
                    (image, title) = (peer.id.avatarName, peer.displayTitle)
                }
                return ["id": .string(String(thread)), "title": .string(title), "icon": .string(icon), "avatar": .string(image)]
            }
            return LoomAppDataUpdate(["peer": peer, "generation": generation, "ready": true, "items": .list(items)], native: LoomAppDataNatives(items: [peers, files]))
        }
    }

    func perform(_ action: LoomActionRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if case let .reorderSaved(values) = action.fields {
            guard !context.isFrozen else { return true }
            let order = values.compactMap { Int64($0.text) }, ids = Set(order), accountId = context.account.peerId, engine = context.engine
            guard ids.count == values.count else { return true }
            savedOrder.set((engine.peers.getForumChannelPinnedTopics(id: accountId) |> castError(SetForumChannelTopicPinnedError.self) |> mapToSignal { current -> Signal<Never, SetForumChannelTopicPinnedError> in
                guard ids.isSubset(of: Set(current)) else { return .complete() }
                var available = order.makeIterator()
                return engine.peers.setForumChannelPinnedTopics(id: accountId, threadIds: current.map { ids.contains($0) ? available.next() ?? $0 : $0 })
            }).start())
            return true
        }
        return Self.performSaved(action, backend, context: context)
    }
    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .toggleSavedPin(inputId) = write.fields else { return false }
        guard !context.isFrozen, let id = backend.peerId(inputId) else { call.fail("failed"); return true }
        backend.complete(call, context.engine.peers.toggleForumChannelTopicPinned(id: context.account.peerId, threadId: id.toInt64()), error: { if case let .limitReached(limit) = $0 { return String(limit) }; return "failed" })
        return true
    }

    static func performSaved(_ action: LoomActionRequest, _ backend: LoomAppDataAccountBackend, context: any AccountContextProtocol) -> Bool {
        let inputId: String
        switch action.fields {
        case .unhideSaved(let id), .deleteSaved(let id): inputId = id
        default: return false
        }
        guard !context.isFrozen, let id = backend.peerId(inputId) else { return true }
        if action.operation == .unhideSaved {
            let hidden = HiddenChatsContext.context(for: context.account)
            if hidden.current.privatePeerIds?.contains(id) == true { context.sayIfRefused(hidden.unhide([id])) }
        } else {
            _ = context.engine.peers.removeForumChannelThread(id: context.account.peerId, threadId: id.toInt64()).startStandalone()
            AppActions.perform(.chatCloseDeletedSavedChat, context, id.toInt64())
        }
        return true
    }
}

final class CreationPhoto: LoomBoundLibrary {
    let context: any AccountContextProtocol
    private let photo: ChatPhoto, complete: ((EnginePeer.Id) -> Void)?, publish: ((Value) -> Void)?
    var missing: [(EnginePeer.Id, AddChannelMemberError)] = []

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, complete, publish) = (context, arguments.native("onComplete"), arguments.native("publish"))
        photo = ChatPhoto(context)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["linkPrefix"] = .string(context.meUrlDisplayPrefix)
        screen.images = LoomPeerAvatars.make(account: context.account, fallback: photo.images)
    }

    func finish(_ result: Value) {
        guard let complete, let raw = Int64(result.text) else { return }
        DispatchQueue.main.async { complete(EnginePeer.Id(raw)) }
    }

    func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] value in
            guard let self else { return }
            switch value {
            case .string("pickPhoto"): photo.pick { _ = screen?.handle("pickedPhoto", [.string($0)]) }
            case .string("removePhoto"): photo.cancel()
            case .string("inactiveChannels"): AppActions.perform(.featureShowInactiveChannels, context, (.create, nil))
            default:
                if case let .list(items) = value, items.count == 2, let raw = Int64(items[0].text) {
                    let id = EnginePeer.Id(raw)
                    let visible = HiddenChatsContext.context(for: context.account).visibility |> map { $0.isVisible(id) }
                    photo.upload(items[1].text, to: id, visible: visible) { [weak context = self.context] in
                        if let context { LoomAppUI.toast(L.unscoped.unknownError, for: context.window) }
                    }
                }
                publish?(value)
                if case let .list(items) = value, let raw = items.first.flatMap({ Int64($0.text) }) { context.openPrivacyLimited(EnginePeer.Id(raw), missing) }
            }
        }
    }
}
