import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils

final class CommunityInfoRowItem: PeerInfoRowItem {

    public let context: (any AccountContextProtocol)
    public let communityId: PeerId

    public private(set) var peer: Peer?
    public private(set) var chatCount: Int32 = 0

    public var title: String {
        peer?.displayTitle ?? L.communityInfo.community
    }

    public var subtitle: String {
        peer == nil ? L.communityInfo.community : L.communityInfo.communityWithChats(Int(chatCount))
    }

    private let disposable = MetaDisposable()
    public var onUpdate: (() -> Void)?

    public init(_ initialSize: NSSize, stableId: AnyHashable, context: (any AccountContextProtocol), communityId: PeerId, viewType: PeerInfoViewType, action: @escaping () -> Void, customTheme: PeerInfoRowTheme? = nil) {
        self.context = context
        self.communityId = communityId

        super.init(initialSize, stableId: stableId, viewType: viewType, action: action, customTheme: customTheme)

        context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)

        let peerSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId))
        let cachedSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: communityId))

        disposable.set((combineLatest(peerSignal, cachedSignal) |> deliverOnMainQueue).start(next: { [weak self] enginePeer, cachedData in
            guard let self else { return }
            self.peer = enginePeer?._asPeer()
            self.chatCount = Int32((cachedData as? CachedCommunityData)?.linkedPeers.count ?? 0)
            self.redraw(animated: true)
            self.onUpdate?()
        }))
    }

    public override var height: CGFloat {
        return 50
    }

    public override var accessibilityLabel: String? {
        return title
    }

    public override var accessibilityValue: String? {
        return subtitle
    }

    public override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }

    public override var accessibilityIncludesChildren: Bool {
        return false
    }

    public override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }

    deinit {
        disposable.dispose()
    }
}
