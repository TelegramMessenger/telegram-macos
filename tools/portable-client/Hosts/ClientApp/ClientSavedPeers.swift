import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSavedPeers {
    private struct Dialog {
        let item: EngineMessageHistorySavedMessagesThread.Item
        let peer: Peer
        let muted: Bool
    }

    private struct Index {
        var ready = false
        var items: [EngineMessageHistorySavedMessagesThread.Item] = []
        var draft: String?

        var peerIds: Set<PeerId> = []
    }

    private struct Snapshot {
        var ready = false
        var dialogs: [Dialog] = []
        var peers: [String: Peer] = [:]
        var draft: String?
    }

    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let dates: Value
    private let snapshot = Promise(Snapshot())
    private let watching = MetaDisposable()
    private var peers: [String: Peer] = [:]

    init(account: Account, labels: ClientLabels, avatars: ClientAvatars, manager: AccountManager<TelegramAccountManagerTypes>) {
        (self.labels, self.avatars) = (labels, avatars)
        engine = TelegramEngine(account: account)
        let locale = ClientLanguage.system.documents
        let format = DateFormatter.dateFormat(fromTemplate: "MdY", options: 0, locale: locale) ?? ""
        let monthFirst = format.first(where: { $0 == "M" || $0 == "d" }) == "M"
        dates = ["h12": false, "monthFirst": .bool(monthFirst),
                 "separator": .string([".", "/", "-"].first(where: format.contains) ?? ".")]
        let postbox = account.postbox
        let visible = HiddenChatsStorage.confirmedAbsent(accountManager: manager, postbox: postbox, userId: account.peerId)
        let index = Promise<Index>()
        index.set(combineLatest(engine.savedDialogIndex() |> deliverOnMainQueue, visible |> deliverOnMainQueue)
            |> map { index, visible -> Index in
                guard visible else { return Index(ready: true) }
                guard let view = index.view, !view.isLoading else { return Index() }
                let ids = Set(view.items.compactMap { $0.peer?.id })
                return Index(ready: true, items: view.items, draft: index.draft, peerIds: ids)
            })
        let peerViews = index.get() |> map(\.peerIds) |> distinctUntilChanged
            |> mapToSignal { ids -> Signal<(Set<PeerId>, CombinedView?), NoError> in
                guard !ids.isEmpty else { return .single((ids, nil)) }
                return postbox.combinedView(keys: ids.map { .peer(peerId: $0, components: []) })
                    |> deliverOnMainQueue |> map { (ids, $0) }
            }
        watching.set(combineLatest(index.get(), peerViews).start(next: { [weak self] index, views in
            guard let self else { return }
            let dialogs = index.items.compactMap { item -> Dialog? in
                guard let id = item.peer?.id, id.toInt64() == item.id, let view = views.1?.views[.peer(peerId: id, components: [])] as? PeerView,
                      let peer = peerViewMainPeer(view), peer.id == id else { return nil }
                return Dialog(item: item, peer: peer, muted: (view.notificationSettings as? TelegramPeerNotificationSettings)?.isMuted == true)
            }
            let peers = dialogs.reduce(into: [String: Peer]()) { $0[String($1.item.id)] = $1.peer }
            self.peers = peers
            self.snapshot.set(.single(Snapshot(ready: index.ready && index.peerIds.isSubset(of: views.0), dialogs: dialogs,
                                               peers: peers, draft: index.draft)))
        }))
    }

    deinit { watching.dispose() }

    func source(_ raw: String) -> PeerId? { peers[raw]?.id }

    func contains(_ source: PeerId) -> Signal<Bool, NoError> {
        let id = String(source.toInt64())
        return snapshot.get() |> map { $0.peers[id] != nil } |> distinctUntilChanged
    }

    func list() -> Signal<Value, NoError> {
        snapshot.get() |> map { [weak self] value -> Value in
            guard let self else { return ["ready": false, "items": []] }
            let now = Int(Date().timeIntervalSince1970)
            let offset = Int(self.engine.account.network.globalTimeDifference)
            let items = value.dialogs.reversed().map { self.row($0, draft: value.draft, offset: offset) }
            return ["ready": .bool(value.ready), "items": .list(items), "accountPeerId": .string(String(self.labels.account.toInt64())),
                    "privateSpace": false, "clock": ["now": .int(now), "dates": self.dates]]
        } |> distinctUntilChanged
    }

    func search(_ query: String) -> Signal<Value, NoError> {
        let empty: Value = ["query": .string(query), "items": []]
        guard query.utf8.count <= 4096, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .single(empty) }
        let matches = snapshot.get() |> map(\.peers) |> distinctUntilChanged(isEqual: { lhs, rhs in
            lhs.count == rhs.count && lhs.allSatisfy { arePeersEqual($0.value, rhs[$0.key]) }
        }) |> mapToSignal { [weak self] peers -> Signal<[Peer], NoError> in
            guard let self, !peers.isEmpty else { return .single([]) }
            var names: [PeerId: [PeerIndexNameRepresentation]] = [:]
            for peer in peers.values {
                let key: String
                if peer.id == labels.account { key = "Peer.MyNotes" }
                else if peer.id.isAnonymousSavedMessages { key = "ChatList.AuthorHidden" }
                else if peer.isDeleted { key = "Peer.DeletedUser" }
                else { continue }
                names[peer.id] = [.title(title: labels.text(key), addressNames: [])]
                if peer.id == labels.account { names[peer.id]?.append(peer.indexName) }
            }
            return engine.messages.searchLocalSavedMessagesPeers(peerId: labels.account, query: query, indexNameMapping: names)
                |> deliverOnMainQueue |> map { $0.map { $0._asPeer() } }
        }
        let results = combineLatest(snapshot.get(), matches)
            |> map { [weak self] value, matches -> Value in
                guard let self else { return empty }
                return ["query": .string(query), "items": .list(matches.compactMap { match in
                    guard let peer = value.peers[String(match.id.toInt64())], arePeersEqual(peer, match) else { return nil }
                    return self.searchPeer(peer)
                })]
            }
        // Пока Postbox ищет, документ не должен показывать строки предыдущего запроса.
        return .single(empty) |> then(results) |> distinctUntilChanged
    }

    func marks(_ ids: [String]) -> Signal<Value, NoError> {
        guard !ids.isEmpty else { return .single([]) }
        return snapshot.get() |> map { [weak self] value in
            guard let self else { return .list([]) }
            return .list(ids.compactMap { id in
                guard let peer = value.peers[id] else { return nil }
                let trust = peer.isScam ? "VoiceOver.Common.Scam" : peer.isFake ? "VoiceOver.Common.Fake" : peer.isVerified ? "VoiceOver.Common.Verified" : ""
                guard !trust.isEmpty || peer.isPremium else { return nil }
                _ = self.avatars.name(peer)
                return ["id": .string(id), "mark": .string("peerStatus:" + id), "markWidth": 16,
                        "trust": .string(trust.isEmpty ? "" : self.labels.text(trust))]
            })
        } |> distinctUntilChanged
    }

    func me() -> Signal<Value, NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: labels.account)) |> map { peer -> Value in
            guard case let .user(user)? = peer else { return .null }
            return ["id": .string(String(user.id.toInt64())), "firstName": .string(user.firstName ?? ""),
                    "lastName": .string(user.lastName ?? ""), "phone": user.phone.map(Value.string) ?? .null]
        } |> deliverOnMainQueue |> distinctUntilChanged
    }

    func togglePin(_ raw: String) -> Signal<Never, SetForumChannelTopicPinnedError> {
        writable() |> castError(SetForumChannelTopicPinnedError.self) |> mapToSignal { [weak self] allowed in
            guard allowed, let self, let source = self.source(raw) else { return .fail(.generic) }
            return self.engine.peers.toggleForumChannelTopicPinned(id: self.labels.account, threadId: source.toInt64())
        }
    }

    func reorder(_ ids: [String]) -> Signal<Never, SetForumChannelTopicPinnedError> {
        guard !ids.isEmpty, ids.count <= 1000, Set(ids).count == ids.count else { return .fail(.generic) }
        let current = engine.peers.getForumChannelPinnedTopics(id: labels.account)
        return current |> castError(SetForumChannelTopicPinnedError.self) |> mapToSignal { [weak self] pins in
            guard let self else { return .fail(.generic) }
            return self.writable() |> castError(SetForumChannelTopicPinnedError.self) |> mapToSignal { [weak self] allowed in
                guard allowed, let self else { return .fail(.generic) }
                let order = ids.compactMap { self.source($0)?.toInt64() }, reordered = Set(order)
                guard order.count == ids.count, reordered.isSubset(of: Set(pins)) else { return .fail(.generic) }
                var next = order.makeIterator()
                return self.engine.peers.setForumChannelPinnedTopics(id: self.labels.account,
                    threadIds: pins.map { reordered.contains($0) ? (next.next() ?? $0) : $0 })
            }
        }
    }

    func delete(_ raw: String) -> Signal<Bool, NoError> {
        writable() |> mapToSignal { [weak self] allowed in
            guard allowed, let self, let source = self.source(raw) else { return .single(false) }
            let remove = self.engine.peers.removeForumChannelThread(id: self.labels.account, threadId: source.toInt64())
            return Signal { subscriber in
                remove.start(completed: { subscriber.putNext(true); subscriber.putCompletion() })
            } |> deliverOnMainQueue
        }
    }

    private func writable() -> Signal<Bool, NoError> {
        engine.data.get(TelegramEngine.EngineData.Item.Configuration.App()) |> deliverOnMainQueue |> map { config in
            guard let value = config.data?["freeze_since_date"] else { return true }
            return ClientAccount.configValue(value) == .int(0)
        }
    }

    private func searchPeer(_ peer: Peer) -> Value {
        let id = String(peer.id.toInt64()), avatar = avatars.name(peer)
        guard let user = peer as? TelegramUser else { return ["id": .string(id), "title": .string(peer.debugDisplayTitle), "avatar": .string(avatar)] }
        return ["id": .string(id), "avatar": .string(avatar), "user": ["firstName": user.firstName.map(Value.string) ?? .null,
                "lastName": user.lastName.map(Value.string) ?? .null, "phone": user.phone.map(Value.string) ?? .null,
                "anonymous": .bool(peer.id.isAnonymousSavedMessages)]]
    }

    private func row(_ dialog: Dialog, draft: String?, offset: Int) -> Value {
        let peer = dialog.peer, message = dialog.item.topMessage, user = peer as? TelegramUser
        let text: String
        if peer.id == labels.account, let draft {
            text = labels.text("ChatList.Draft") + " " + draft
        } else {
            text = message.map { preview($0, peer: peer) } ?? ""
        }
        return ["id": .string(String(dialog.item.id)), "title": .string(peer.debugDisplayTitle), "avatar": .string(avatars.name(peer)),
                "isSelf": .bool(peer.id == labels.account), "anonymous": .bool(peer.id.isAnonymousSavedMessages), "userPeer": .bool(user != nil),
                "deleted": .bool(user != nil && user?.firstName == nil && user?.lastName == nil),
                "pinned": .bool(dialog.item.pinnedIndex != nil), "muted": .bool(dialog.muted), "text": .string(text),
                "messageDate": message.map { .int(Int($0.timestamp) - offset) } ?? .null,
                "threadId": message?.threadId.flatMap { $0 == dialog.item.id ? .string(String($0)) : nil } ?? .null]
    }

    private func preview(_ message: Message, peer: Peer) -> String {
        let protectedSource = (peer as? TelegramChannel)?.flags.contains(.copyProtectionEnabled) == true
            || (peer as? TelegramGroup)?.flags.contains(.copyProtectionEnabled) == true
        guard !protectedSource, !ClientMedia.restricted(message), !message.containsSecretMedia,
              !message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }),
              message.textEntitiesAttribute?.entities.contains(where: { $0.type == .Spoiler }) != true else { return "" }
        return labels.preview(message)
    }
}

private extension TelegramEngine {
    func savedDialogIndex() -> Signal<(view: MessageHistorySavedMessagesIndexView?, draft: String?), NoError> {
        let key: PostboxViewKey = .savedMessagesIndex(peerId: account.peerId)
        let state: PostboxViewKey = .chatInterfaceState(peerId: account.peerId)
        return account.postbox.combinedView(keys: [key, state]) |> map { views in
            let embedded = (views.views[state] as? ChatInterfaceStateView)?.value
            let draft = embedded.flatMap { value -> String? in
                guard value.overrideChatTimestamp != nil,
                      case let .textEntities(text, entities)? = _internal_decodeStoredChatInterfaceState(state: value)?.synchronizeableInputState?.content,
                      !entities.contains(where: { $0.type == .Spoiler }) else { return nil }
                return text
            }
            return (views.views[key] as? MessageHistorySavedMessagesIndexView, draft)
        }
    }
}
