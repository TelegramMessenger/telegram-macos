import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import Localization
import TelegramContext
import TelegramUtils
import InputDataUI
import ShortPeerRow
import HiddenChats
import LoomCore
import LoomTelegram

enum SelectivePrivacyPeersLoomLibrary {
    private final class Store {
        var peers: [SelectivePrivacyPeer]
        var push: ((Value) -> Void)?
        let addDisposable = MetaDisposable()

        init(peers: [SelectivePrivacyPeer]) {
            self.peers = peers
        }

        deinit {
            addDisposable.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, title: String, initialPeers: [PeerId: SelectivePrivacyPeer], premiumUsers: Bool?, enableForBots: Bool?, updated: @escaping ([PeerId: SelectivePrivacyPeer]) -> Void) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let visibility = HiddenChatsContext.context(for: context.account).current
        let hiddenExceptions = initialPeers.filter { !visibility.allowsActivity(from: $0.key) }
        let store = Store(peers: visiblePeers(initialPeers, visibility: visibility, premiumUsers: premiumUsers, enableForBots: enableForBots))

        func publish() {
            images.update(store.peers.map { $0.peer })
            store.push?(.record(["ready": .bool(true), "items": .list(store.peers.map(record))]))
        }

        func apply(_ peers: [SelectivePrivacyPeer]) {
            store.peers = peers
            publish()
            var result: [PeerId: SelectivePrivacyPeer] = [:]
            for peer in peers {
                result[peer.peer.id] = peer
            }
            updated(result.merging(hiddenExceptions, uniquingKeysWith: { current, _ in current }))
        }

        func position(_ value: Value?) -> Int? {
            guard let id = value?.text else { return nil }
            return store.peers.firstIndex(where: { String($0.peer.id.toInt64()) == id })
        }

        libraries.implementSource("privacyExceptions.list") { _, _, update in
            store.push = update
            publish()
            return { store.push = nil }
        }
        libraries.implementAction("privacyExceptions.remove") { args, _ in
            guard let index = position(args.first) else { return }
            var peers = store.peers
            peers.remove(at: index)
            apply(peers)
        }
        libraries.implementAction("privacyExceptions.add") { _, _ in
            let selected = (AppActions.perform(.settingsSelectPrivacyPeers, context, (context.window, title, premiumUsers != nil, enableForBots != nil, Set(store.peers.map { $0.peer.id }))) ?? .single([]))
                |> deliverOnMainQueue
                |> mapToSignal { peerIds -> Signal<[SelectivePrivacyPeer], NoError> in
                    let current = store.peers
                    return context.account.postbox.transaction { transaction in
                        merged(current, picked: peerIds, transaction: transaction)
                    }
                }
                |> deliverOnMainQueue
            store.addDisposable.set(selected.start(next: apply))
        }
        libraries.implementAction("privacyExceptions.open") { args, call in
            guard let index = position(args.first), case let id = store.peers[index].peer.id, id.namespace != Namespaces.Peer.Empty, let view = call.origin as? NSView, let navigation = LoomScreenController.owner(of: view)?.navigationController else { return }
            AppActions.perform(.settingsOpenPeerInfo, context, (navigation, id))
        }
        return (libraries, images)
    }

    static func visiblePeers(_ peers: [PeerId: SelectivePrivacyPeer], visibility: HiddenChatsVisibility, premiumUsers: Bool?, enableForBots: Bool?) -> [SelectivePrivacyPeer] {
        var result = Array(peers.values).filter { visibility.allowsActivity(from: $0.peer.id) }
        if premiumUsers == true {
            result.insert(SelectivePrivacyPeer(peer: TelegramFilterCategory(category: .premiumUsers), participantCount: nil), at: 0)
        }
        if enableForBots == true {
            result.insert(SelectivePrivacyPeer(peer: TelegramFilterCategory(category: .miniApps), participantCount: nil), at: 0)
        }
        return result
    }

    static func merged(_ current: [SelectivePrivacyPeer], picked peerIds: [PeerId], transaction: Transaction) -> [SelectivePrivacyPeer] {
        let selectedPeerIds = Set(peerIds)
        var updatedPeers = current.filter { selectedPeerIds.contains($0.peer.id) }
        var existingIds = Set(updatedPeers.map { $0.peer.id })
        for peerId in peerIds {
            guard existingIds.insert(peerId).inserted else {
                continue
            }
            if let peer = transaction.getPeer(peerId) {
                var participantCount: Int32?
                if let channel = peer as? TelegramChannel, case .group = channel.info, let cachedData = transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData {
                    participantCount = cachedData.participantsSummary.memberCount
                }
                updatedPeers.append(SelectivePrivacyPeer(peer: peer, participantCount: participantCount))
            } else if peerId.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace {
                updatedPeers.insert(SelectivePrivacyPeer(peer: TelegramFilterCategory(category: .init(rawValue: Int32(peerId.id._internalGetInt64Value()))), participantCount: nil), at: 0)
            }
        }
        return updatedPeers
    }

    static func record(_ peer: SelectivePrivacyPeer) -> Value {
        var status = ""
        if let count = peer.participantCount {
            let count = Int(count)
            status = L.privacySettings.groupMembersCount(count).replacingOccurrences(of: "\(count)", with: count.separatedNumber)
        }
        return .record([
            "id": .string(String(peer.peer.id.toInt64())),
            "title": .string(peer.peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.peer.id)),
            "status": .string(status),
        ])
    }
}
