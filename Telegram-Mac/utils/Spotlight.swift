import Cocoa
import CoreSpotlight

import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import MurMurHash32
import TelegramTheme
import TelegramLinks
import HiddenChats

public enum SpotlightIdentifierSource : Equatable {
    case peerId(PeerId)
    
    fileprivate var stringValue: String {
        switch self {
        case let .peerId(peerId):
            return "peerId:\(peerId.toInt64())"
        }
    }
}

public struct SpotlightIdentifier : Hashable {
    public let recordId: AccountRecordId
    public let source:SpotlightIdentifierSource
    
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(stringValue)
    }
    
    fileprivate var stringValue: String {
        return "accountId=\(recordId.int64)&source=\(source.stringValue)"
    }
}
@available(macOS 10.13, *)
private func makeSearchItem(for peer: Peer, index: Int, accountPeer: Peer, accountId: AccountRecordId, thumbnailData: Data?) -> SpotlightItem {
    let key = SpotlightIdentifier(recordId: accountId, source: .peerId(peer.id))
    let attributeSet = CSSearchableItemAttributeSet(itemContentType: kUTTypeData as String)
    attributeSet.title = peer.displayTitle + " → \(accountPeer.addressName ?? accountPeer.displayTitle)"
    attributeSet.contentDescription = "Popular contact in telegram"
    attributeSet.thumbnailData = thumbnailData
    attributeSet.creator = "Telegram"
    attributeSet.kind = "Contact"
    
    return .recentPeer(key, index, CSSearchableItem(uniqueIdentifier: key.stringValue, domainIdentifier: Bundle.main.bundleIdentifier!, attributeSet: attributeSet), peer)
}

private enum SpotlightItem : Identifiable, Comparable {
    public static func == (lhs: SpotlightItem, rhs: SpotlightItem) -> Bool {
        switch lhs {
        case let .recentPeer(id, index, _, lhsPeer):
            if case .recentPeer(id, index, _, let rhsPeer) = rhs {
                return lhsPeer.isEqual(rhsPeer)
            } else {
                return false
            }
        }
    }
    
    case recentPeer(SpotlightIdentifier, Int, CSSearchableItem, Peer)

    public static func < (lhs: SpotlightItem, rhs: SpotlightItem) -> Bool {
        return lhs.index < rhs.index
    }
    public var index: Int {
        switch self {
        case let .recentPeer(_, index, _, _):
            return index
        }
    }
    public var stableId: SpotlightIdentifier {
        switch self {
        case let .recentPeer(id, _, _, _):
            return id
        }
    }
    public var item:CSSearchableItem {
        switch self {
        case let .recentPeer(_, _, item, _):
            return item
        }
    }
}



private final class SpotlightIndexedItems {
    var items: [SpotlightItem] = []
}

public final class SpotlightContext {
    private static let queue = Queue(name: "SpotlightContext", qos: .utility)

    public let engine: TelegramEngine
    private let disposable = MetaDisposable()
    private let hiddenDisposable = MetaDisposable()
    private let indexed = SpotlightIndexedItems()
    public init(engine: TelegramEngine) {
        self.engine = engine
        if #available(macOS 10.12, *) {
            let accountPeer = engine.account.postbox.loadedPeerWithId(engine.account.peerId)
            
            
            let recentlyRaw: Signal<[Peer], NoError> = engine.peers.recentlySearchedPeers() |> map { items -> [Peer] in
                items.compactMap { $0.peer.chatMainPeer }
            }
            let recently: Signal<[Peer], NoError> = recentlyRaw |> distinctUntilChanged(isEqual: { previous, current -> Bool in
                previous.count == current.count
            })
            let recentPeersSignal: Signal<[Peer], NoError> = engine.peers.recentPeers() |> mapToSignal { recent -> Signal<[Peer], NoError> in
                switch recent {
                case .disabled:
                    return .single([])
                case let .peers(peers):
                    return .single(peers)
                }
            }
            let combinedPeers: Signal<[Peer], NoError> = combineLatest(recently, recentPeersSignal) |> map { first, second -> [Peer] in
                first + second
            }
            let peers: Signal<[Peer], NoError> = combinedPeers |> distinctUntilChanged(isEqual: { previous, current -> Bool in
                previous.count == current.count
            })
            let hiddenPeerIdsRaw: Signal<Set<PeerId>, NoError> = HiddenChatsContext.context(for: engine.account).visibility |> map { $0.hiddenPeerIds }
            let hiddenPeerIds: Signal<Set<PeerId>, NoError> = hiddenPeerIdsRaw |> distinctUntilChanged
            let combinedSpotlight: Signal<(Peer, [Peer], Set<PeerId>), NoError> = combineLatest(queue: .mainQueue(), accountPeer, peers, hiddenPeerIds)
            let mappedSpotlight: Signal<(Peer, [Peer], Data?), NoError> = combinedSpotlight |> map { accountPeer, peers, hiddenPeerIds -> (Peer, [Peer], Data?) in
                let visible = peers.filter { !hiddenPeerIds.contains($0.id) }
                return (accountPeer, visible, visible.isEmpty ? nil : theme.icons.appUpdate.data)
            }
            let signal: Signal<(Peer, [Peer], Data?), NoError> = mappedSpotlight |> deliverOn(SpotlightContext.queue)

            let indexed = self.indexed
            let accountId = engine.account.id
            hiddenDisposable.set((hiddenPeerIds |> deliverOn(SpotlightContext.queue)).start(next: { hiddenPeerIds in
                guard !hiddenPeerIds.isEmpty else {
                    return
                }
                CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: hiddenPeerIds.map { SpotlightIdentifier(recordId: accountId, source: .peerId($0)).stringValue }, completionHandler: nil)
            }))
            disposable.set(signal.start(next: { accountPeer, visible, thumbnailData in
                var items: [SpotlightItem] = []
                for (i, peer) in visible.enumerated() {
                    if #available(OSX 10.13, *) {
                        items.append(makeSearchItem(for: peer, index: i, accountPeer: accountPeer, accountId: accountId, thumbnailData: thumbnailData))
                    } else {
                        // Fallback on earlier versions
                    }
                }
                
                let (delete, insert, update) = mergeListsStableWithUpdates(leftList: indexed.items, rightList: items)
                
                if !insert.isEmpty || !update.isEmpty {
                    CSSearchableIndex.default().indexSearchableItems(insert.map { $0.1.item }, completionHandler: nil)
                    CSSearchableIndex.default().indexSearchableItems(update.map { $0.1.item }, completionHandler: nil)
                }
                
                var deleted: [SpotlightItem] = []
                for index in delete.reversed() {
                    deleted.append(indexed.items.remove(at: index))
                }
                
                indexed.items = items
                if !deleted.isEmpty {
                    CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: deleted.map { $0.stableId.stringValue }, completionHandler: nil)
                }
            }))
        }
       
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

public func parseSpotlightIdentifier(_ unique: String) -> SpotlightIdentifier? {
    let (vars, _) = urlVars(with: unique)
    
    if let source = vars["source"], let rawAccountId = vars["accountid"], let int64AccountId = Int64(rawAccountId)  {
        let accountId = AccountRecordId(rawValue: int64AccountId)
        let sourceComponents = source.components(separatedBy: ":")
        if sourceComponents.count == 2 {
            switch sourceComponents[0] {
            case "peerId":
                if let id = Int64(sourceComponents[1]) {
                    let peerId = PeerId(id)
                    return SpotlightIdentifier(recordId: accountId, source: .peerId(peerId))
                }
            default:
                break
            }
        }
    }

    
    return nil
}

