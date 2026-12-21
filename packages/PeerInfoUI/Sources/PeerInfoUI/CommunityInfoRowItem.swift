import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils; import FeatureNavigation

final class CommunityInfoRowItem: PeerInfoButtonRowItem {

    let communityId: PeerId

    private(set) var peer: Peer?
    private(set) var chatCount: Int32 = 0

    private(set) var hiddenLink = false
    var title: String { peer?.displayTitle ?? L.communityInfo.community }

    var subtitle: String { peer == nil ? L.communityInfo.community : L.communityInfo.communityWithChats(Int(chatCount)) }

    private let disposable = MetaDisposable()
    var onUpdate: (() -> Void)?

    init(_ initialSize: NSSize, stableId: AnyHashable, context: (any AccountContextProtocol), peerId: PeerId, communityId: PeerId, viewType: PeerInfoViewType, customTheme: PeerInfoRowTheme? = nil) {
        self.communityId = communityId

        super.init(initialSize, stableId: stableId, viewType: viewType, action: { AppActions.perform(.featureShowCommunityView, context, communityId) }, customTheme: customTheme)

        context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)

        let peerSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId))
        let cachedSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: communityId))

        disposable.set((combineLatest(peerSignal, cachedSignal) |> deliverOnMainQueue).start(next: { [weak self] enginePeer, cachedData in
            guard let self else { return }
            self.peer = enginePeer?._asPeer()
            let links = (cachedData as? CachedCommunityData)?.linkedPeers ?? []
            self.chatCount = Int32(links.count)
            self.hiddenLink = links.contains { $0.peerId == peerId && $0.visible == false }
            self.redraw(animated: true)
            self.onUpdate?()
        }))
    }

    override var height: CGFloat { 50 }

    override var accessibilityLabel: String? { title }

    override var accessibilityValue: String? { subtitle }

    deinit { disposable.dispose() }
}
