import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils; import FeatureNavigation

final class CommunityInfoRowItem: PeerInfoRowItem {

    let communityId: EnginePeer.Id

    private(set) var peer: EnginePeer?
    private(set) var chatCount: Int32 = 0

    private(set) var hiddenLink = false
    private let disposable = MetaDisposable()
    var onUpdate: (() -> Void)?

    init(_ initialSize: NSSize, stableId: AnyHashable, context: (any AccountContextProtocol), peerId: EnginePeer.Id, communityId: EnginePeer.Id, viewType: PeerInfoViewType) {
        self.communityId = communityId

        super.init(initialSize, stableId: stableId, viewType: viewType, cardLayout: PeerInfoCardAppearance.cardLayout,
                   action: { AppActions.perform(.featureShowCommunityView, context, communityId) })

        context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)

        let peerSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId))
        let cachedSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: communityId))

        disposable.set((combineLatest(peerSignal, cachedSignal) |> deliverOnMainQueue).start(next: { [weak self] enginePeer, cachedData in
            guard let self else { return }
            self.peer = enginePeer
            let links = (cachedData as? CachedCommunityData)?.linkedPeers ?? []
            self.chatCount = Int32(links.count)
            self.hiddenLink = links.contains { $0.peerId == peerId && $0.visible == false }
            self.redraw(animated: true)
            self.onUpdate?()
        }))
    }

    override var height: CGFloat { 50 }

    deinit { disposable.dispose() }
}
