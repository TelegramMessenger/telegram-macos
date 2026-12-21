import Cocoa
import CoreSpotlight

import TelegramCore
import Postbox
import SwiftSignalKit
import LoomCore
import LoomAppKit
import TelegramTheme
import TelegramLinks
import HiddenChats

struct SpotlightIdentifier: Hashable {
    let recordId: AccountRecordId
    let peerId: PeerId

    fileprivate var stringValue: String {
        "accountId=\(recordId.int64)&source=peerId:\(peerId.toInt64())"
    }
}

private func makeSearchItem(for peer: Peer, index: Int, accountPeer: Peer, accountId: AccountRecordId, thumbnailData: Data?) -> SpotlightItem {
    let key = SpotlightIdentifier(recordId: accountId, peerId: peer.id)
    let attributeSet = CSSearchableItemAttributeSet(itemContentType: kUTTypeData as String)
    attributeSet.title = peer.displayTitle + " → \(accountPeer.addressName ?? accountPeer.displayTitle)"
    attributeSet.contentDescription = "Popular contact in telegram"
    attributeSet.thumbnailData = thumbnailData
    attributeSet.creator = "Telegram"
    attributeSet.kind = "Contact"
    
    return SpotlightItem(stableId: key, index: index, item: CSSearchableItem(uniqueIdentifier: key.stringValue, domainIdentifier: Bundle.main.bundleIdentifier!, attributeSet: attributeSet), peer: peer)
}

private struct SpotlightItem: Equatable {
    let stableId: SpotlightIdentifier
    let index: Int
    let item: CSSearchableItem
    let peer: Peer

    static func == (lhs: SpotlightItem, rhs: SpotlightItem) -> Bool {
        lhs.stableId == rhs.stableId && lhs.index == rhs.index && lhs.peer.isEqual(rhs.peer)
    }

}

private final class SpotlightIndexedItems {
    var items: [SpotlightItem] = []
}

final class SpotlightContext {
    private static let queue = Queue(name: "SpotlightContext", qos: .utility)

    let engine: TelegramEngine
    private let disposable = MetaDisposable()
    private let hiddenDisposable = MetaDisposable()
    private let indexed = SpotlightIndexedItems()
    init(engine: TelegramEngine) {
        self.engine = engine
        let accountPeer = engine.account.postbox.loadedPeerWithId(engine.account.peerId)

        let recently = engine.peers.recentlySearchedPeers()
        |> map { items in items.compactMap { $0.peer.chatMainPeer } }
        |> distinctUntilChanged(isEqual: { $0.count == $1.count })
        let frequent = engine.peers.recentPeers() |> map { recent -> [Peer] in
            if case let .peers(peers) = recent { return peers }
            return []
        }
        let peers = combineLatest(recently, frequent) |> map { $0 + $1 } |> distinctUntilChanged(isEqual: { $0.count == $1.count })
        let hiddenPeerIds = HiddenChatsContext.context(for: engine.account).visibility |> map { $0.hiddenPeerIds } |> distinctUntilChanged
        let combinedSpotlight: Signal<(Peer, [Peer], Set<PeerId>), NoError> = combineLatest(queue: .mainQueue(), accountPeer, peers, hiddenPeerIds)
        let mappedSpotlight: Signal<(Peer, [Peer], Data?), NoError> = combinedSpotlight |> map { accountPeer, peers, hiddenPeerIds -> (Peer, [Peer], Data?) in
            let visible = peers.filter { !hiddenPeerIds.contains($0.id) }
            return (accountPeer, visible, visible.isEmpty ? nil : NSBitmapImageRep(cgImage: theme.icons[.appUpdate]).representation(using: .png, properties: [:]))
        }
        let signal: Signal<(Peer, [Peer], Data?), NoError> = mappedSpotlight |> deliverOn(SpotlightContext.queue)

        let indexed = self.indexed
        let accountId = engine.account.id
        hiddenDisposable.set((hiddenPeerIds |> deliverOn(SpotlightContext.queue)).start(next: { hiddenPeerIds in
            guard !hiddenPeerIds.isEmpty else {
                return
            }
            CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: hiddenPeerIds.map { SpotlightIdentifier(recordId: accountId, peerId: $0).stringValue }, completionHandler: nil)
        }))
        disposable.set(signal.start(next: { accountPeer, visible, thumbnailData in
            let items = visible.enumerated().map { index, peer in
                makeSearchItem(for: peer, index: index, accountPeer: accountPeer, accountId: accountId, thumbnailData: thumbnailData)
            }
            let changes = LoomListMerge.mergeKeyed(left: indexed.items, right: items, id: \.stableId, isEqual: ==)

            let changed = changes.inserted.map { $0.item.item } + changes.updated.map { $0.item.item }
            if !changed.isEmpty { CSSearchableIndex.default().indexSearchableItems(changed, completionHandler: nil) }

            let moved = Set(changes.inserted.compactMap(\.oldIndex))
            let deleted = changes.removed.filter { !moved.contains($0) }.map { indexed.items[$0].stableId.stringValue }
            indexed.items = items
            if !deleted.isEmpty {
                CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: deleted, completionHandler: nil)
            }
        }))
    }

    deinit {
        disposable.dispose()
        hiddenDisposable.dispose()
        let indexed = self.indexed
        SpotlightContext.queue.async {
            let identifiers = indexed.items.map { $0.stableId.stringValue }
            indexed.items = []
            CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: identifiers, completionHandler: nil)
        }
    }
}

func parseSpotlightIdentifier(_ unique: String) -> SpotlightIdentifier? {
    let (vars, _) = urlVars(with: unique)
    guard let account = vars["accountid"].flatMap(Int64.init), let source = vars["source"] else { return nil }
    let parts = source.components(separatedBy: ":")
    guard parts.count == 2, parts[0] == "peerId", let peer = Int64(parts[1]) else { return nil }
    return SpotlightIdentifier(recordId: AccountRecordId(rawValue: account), peerId: PeerId(peer))
}
