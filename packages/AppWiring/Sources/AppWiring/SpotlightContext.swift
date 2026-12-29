import Foundation
import HiddenChats
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramUtils

public struct SpotlightIdentifier: Hashable {
    public let recordId: AccountRecordId
    public let peerId: EnginePeer.Id

    var stringValue: String {
        "accountId=\(recordId.int64)&source=peerId:\(peerId.toInt64())"
    }
}

final class SpotlightContext {
    private static let queue = Queue(name: "SpotlightContext", qos: .utility)

    let engine: TelegramEngine
    private let disposable = DisposableSet()
    private let publisher: PlatformSearchPublisher

    init(engine: TelegramEngine, thumbnail: PlatformImage?, index: PlatformSearchIndex) {
        self.engine = engine
        let publisher = PlatformSearchPublisher(index: index)
        self.publisher = publisher
        let accountId = engine.account.id
        let accountName = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId))
        |> mapToSignal { peer -> Signal<String, NoError> in peer.map { .single($0.addressName ?? $0._asPeer().displayTitle) } ?? .complete() }

        let recently = engine.peers.recentlySearchedPeers()
        |> map { items in items.compactMap { $0.peer.chatMainPeer } }
        let frequent = engine.peers.recentPeers() |> map { recent in
            if case let .peers(peers) = recent { return peers }
            return []
        }
        let entries = combineLatest(queue: SpotlightContext.queue, accountName, combinedPeers(recently, frequent)) |> map { accountName, peers -> [PlatformSearchEntry] in
            peers.map { peer in
                PlatformSearchEntry(id: SpotlightIdentifier(recordId: accountId, peerId: peer.id).stringValue,
                                    title: peer.displayTitle + " → \(accountName)",
                                    detail: "Popular contact in telegram", thumbnail: thumbnail, kind: "Contact")
            }
        }
        let hiddenPeerIds = HiddenChatsContext.context(for: engine.account).visibility |> map { $0.hiddenPeerIds } |> distinctUntilChanged

        disposable.add((hiddenPeerIds |> deliverOn(SpotlightContext.queue)).start(next: { hiddenPeerIds in
            publisher.hide(Set(hiddenPeerIds.map { SpotlightIdentifier(recordId: accountId, peerId: $0).stringValue }))
        }))
        disposable.add(entries.start(next: { publisher.show($0) }))
    }

    deinit {
        disposable.dispose()
        let publisher = self.publisher
        SpotlightContext.queue.async { publisher.show([]) }
    }
}

public final class SpotlightAccounts {
    private let index: PlatformSearchIndex, isLocked: () -> Bool
    private var contexts: [AccountRecordId: SpotlightContext] = [:]
    private var accounts: [Account] = [], thumbnail: () -> PlatformImage? = { nil }

    public init(index: PlatformSearchIndex = Platform.current.searchIndex, isLocked: @escaping () -> Bool = { false }) {
        (self.index, self.isLocked) = (index, isLocked)
    }

    public func show(_ accounts: [Account], thumbnail: @autoclosure @escaping () -> PlatformImage?) {
        (self.accounts, self.thumbnail) = (accounts, thumbnail)
        update()
    }

    public func update() {
        let accounts = isLocked() ? [] : accounts
        contexts = contexts.filter { _, context in accounts.contains { $0 === context.engine.account } }
        for account in accounts where contexts[account.id] == nil {
            contexts[account.id] = SpotlightContext(engine: TelegramEngine(account: account), thumbnail: thumbnail(), index: index)
        }
    }
}

public final class SpotlightRequests {
    private let context: () -> (any AccountContextProtocol)?
    private var waiting: SpotlightIdentifier?

    public init(context: @escaping () -> (any AccountContextProtocol)?) { self.context = context }

    public func open(_ request: PlatformSearchRequest) {
        guard case let .open(id, _) = request, let found = parseSpotlightIdentifier(id) else { return }
        waiting = found
        openWaiting()
    }

    public func openWaiting() {
        guard let found = waiting, let context = context(), let shared = context.sharedContext as? AppShared,
              !shared.lock.deferUntilUnlock({ [weak self] in self?.openWaiting() }) else { return }
        waiting = nil
        if context.account.id == found.recordId { return context.openChat(.peer(found.peerId)) }
        shared.switchToAccount(id: found.recordId, action: .chat(found.peerId, necessary: true))
    }
}

func parseSpotlightIdentifier(_ unique: String) -> SpotlightIdentifier? {
    let (vars, _) = urlVars(with: unique)
    guard let account = vars["accountid"].flatMap(Int64.init), let source = vars["source"] else { return nil }
    let parts = source.components(separatedBy: ":")
    guard parts.count == 2, parts[0] == "peerId", let peer = Int64(parts[1]) else { return nil }
    return SpotlightIdentifier(recordId: AccountRecordId(rawValue: account), peerId: EnginePeer.Id(peer))
}
