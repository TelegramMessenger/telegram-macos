import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

extension PeerChannelMemberCategoriesContextsManager: LoomMemberRequests {}

final class ClientContext: LoomBackendContext {
    private let engine: TelegramEngine
    let peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager
    let activeSessionsContext: ActiveSessionsContext
    let blockedPeersContext: BlockedPeersContext
    let webSessions: WebSessionsContext
    private(set) lazy var starsContext = engine.payments.peerStarsContext()
    private(set) lazy var tonContext = engine.payments.peerTonContext()
    private(set) lazy var starsSubscriptionsContext = engine.payments.peerStarsSubscriptionsContext(starsContext: starsContext)
    private(set) lazy var giftAuctionsManager = GiftAuctionsManager(account: engine.account)
    var facts: () -> ClientFolderSettings.Facts = { ClientFolderSettings.Facts() }

    init(_ engine: TelegramEngine) {
        self.engine = engine
        (activeSessionsContext, webSessions) = (engine.privacy.activeSessions(), engine.privacy.webSessions())
        blockedPeersContext = BlockedPeersContext(account: engine.account, subject: .blocked)
        peerChannelMemberCategoriesContextsManager = PeerChannelMemberCategoriesContextsManager(engine, account: engine.account)
    }

    var isPremium: Bool { facts().isPremium }
    var isFrozen: Bool { false }
    var premiumIsBlocked: Bool { true }
    var timeDifference: TimeInterval { engine.account.network.globalTimeDifference }
    var meUrlPrefix: String { "https://t.me/" }
    var recentlyUserPeerIds: Signal<[PeerId], NoError> { .single([]) }
}
