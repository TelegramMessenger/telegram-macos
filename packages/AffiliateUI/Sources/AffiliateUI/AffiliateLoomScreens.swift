import PeerAvatarHooks
import InputDataUI
import LoomPeerImages
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils

extension LoomPeerAvatars: @retroactive FeaturePeerAvatarSource {
    public func replacePeerList(_ peers: [Peer]) {
        self.replacePeers(peers)
    }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var affiliateOpenPeerInfo: Self { .init("affiliate.openPeerInfo") }
}

public enum AffiliateLoomScreens {
    public static func register() {
        FeaturePeerAvatars.makeProvider = { account, fallback, roundsForumAvatars, placeholderFont in
            LoomPeerAvatars(account: account, fallback: fallback, roundsForumAvatars: roundsForumAvatars, placeholderFont: placeholderFont)
        }
        FeaturePeerAvatars.peerDisplayTitleProvider = { $0.displayTitle }
        LoomScreenRegistry.register("affiliate.start", bundle: .module) { context, arguments in
            let peerId = arguments.native("peerId", as: PeerId.self) ?? PeerId(Int64(arguments.state["peerId"]?.asInt ?? 0))
            let starRefProgram = arguments.native("starRefProgram", as: TelegramStarRefProgram.self)
            return Affiliate_StartLoomLibrary.make(context: context, peerId: peerId, starRefProgram: starRefProgram)
        }
        LoomScreenRegistry.register("affiliate.link", bundle: .module) { context, arguments in
            let peerId = arguments.native("peerId", as: PeerId.self) ?? PeerId(Int64(arguments.state["peerId"]?.asInt ?? 0))
            let botId = arguments.native("botId", as: PeerId.self) ?? PeerId(Int64(arguments.state["botId"]?.asInt ?? 0))
            return AffiliateLinkLoomLibrary.make(context: context, peerId: peerId, botId: botId)
        }
    }
}
