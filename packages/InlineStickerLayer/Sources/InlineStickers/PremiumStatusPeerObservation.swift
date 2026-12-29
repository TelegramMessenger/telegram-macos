import SwiftSignalKit
import TelegramCore

package final class PremiumStatusPeerObservation {
    private let disposable = MetaDisposable()
    private weak var owner: AnyObject?
    private var peer: EngineRawPeer?
    private var onUpdate: ((EngineRawPeer) -> Void)?
    private var generation: UInt64 = 0

    package init() {}

    package func update(peer: EngineRawPeer, account: Account, enabled: Bool, onUpdate: @escaping (EngineRawPeer) -> Void) {
        let peerId = peer.id
        update(peer: peer, owner: account, enabled: enabled, observe: {
            TelegramEngine(account: account).data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> map { $0?._asPeer() }
            |> filter { $0 != nil }
            |> map { $0! }
            |> deliverOnMainQueue
        }, onUpdate: onUpdate)
    }

    package func update(peer: EngineRawPeer, owner: AnyObject, enabled: Bool, observe: () -> Signal<EngineRawPeer, NoError>, onUpdate: @escaping (EngineRawPeer) -> Void) {
        guard enabled else {
            self.generation &+= 1
            self.owner = nil
            self.peer = nil
            self.onUpdate = nil
            self.disposable.set(nil)
            return
        }

        let isCurrent = self.owner === owner && self.peer?.id == peer.id
        self.owner = owner
        self.peer = peer
        self.onUpdate = onUpdate
        guard !isCurrent else {
            return
        }

        self.generation &+= 1
        let generation = self.generation
        self.disposable.set(nil)
        let updatedPeer = observe()

        let subscription = updatedPeer.start(next: { [weak self] updated in
            guard let self, self.generation == generation, let current = self.peer else {
                return
            }
            if !updated.isEqual(current) {
                self.peer = updated
                self.onUpdate?(updated)
            }
        })
        if self.generation == generation {
            self.disposable.set(subscription)
        } else {
            subscription.dispose()
        }
    }

    deinit {
        disposable.dispose()
    }
}
