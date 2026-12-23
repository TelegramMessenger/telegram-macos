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
    private let snapshot = Promise(Snapshot())
    private let watching = MetaDisposable()
    private var peers: [String: Peer] = [:]

    init(account: Account, labels: ClientLabels, avatars: ClientAvatars, manager: AccountManager<TelegramAccountManagerTypes>) {
        (self.labels, self.avatars) = (labels, avatars)
        engine = TelegramEngine(account: account)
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
            let items = value.dialogs.map { self.row($0, draft: value.draft) }
            return ["ready": .bool(value.ready), "items": .list(items)]
        } |> distinctUntilChanged
    }

    func search(_ query: String) -> Signal<Value, NoError> {
        let empty: Value = ["query": .string(query), "items": []]
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .single(empty) }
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
        return combineLatest(snapshot.get(), matches)
            |> map { [weak self] value, matches -> Value in
                guard let self else { return empty }
                return ["query": .string(query), "items": .list(matches.compactMap { match in
                    guard let peer = value.peers[String(match.id.toInt64())], arePeersEqual(peer, match) else { return nil }
                    return .record(LoomRecord(self.namedPeer(peer)))
                })]
            }
            |> distinctUntilChanged
    }

    private func namedPeer(_ peer: Peer) -> [String: Value] {
        ["id": .string(String(peer.id.toInt64())), "title": .string(labels.person(peer)), "avatar": .string(avatars.name(peer)),
         "isSelf": .bool(peer.id == labels.account), "anonymous": .bool(peer.id.isAnonymousSavedMessages), "userPeer": .bool(peer is TelegramUser),
         "deleted": .bool(peer.isDeleted)]
    }

    private func row(_ dialog: Dialog, draft: String?) -> Value {
        let peer = dialog.peer, message = dialog.item.topMessage
        var fields = namedPeer(peer)
        fields["pinned"] = .bool(dialog.item.pinnedIndex != nil)
        fields["muted"] = .bool(dialog.muted)
        fields["date"] = .string(message.map { labels.brief($0.timestamp) } ?? "")
        if peer.id == labels.account, let draft {
            fields["text"] = .string(labels.text("ChatList.Draft") + " " + draft)
        } else {
            fields["text"] = .string(message.map { preview($0, peer: peer) } ?? "")
        }
        return .record(LoomRecord(fields))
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
