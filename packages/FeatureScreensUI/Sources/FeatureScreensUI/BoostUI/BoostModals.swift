import PlatformServices
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import Colors; import FoundationUtils
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

final class BoostsOverview: LoomBoundLibrary {
    private let context: any AccountContextProtocol, peer: Peer, boosts: ChannelBoostStatus, arguments: LoomScreenArguments

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peer = arguments.native("peer", as: Peer.self),
              let boosts = arguments.native("boosts", as: ChannelBoostStatus.self) else { return nil }
        (self.context, self.peer, self.boosts, self.arguments) = (context, peer, boosts, arguments)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let myStatus: MyBoostStatus? = arguments.native("myStatus"), source: BoostChannelSource = arguments.native("source") ?? .basic
        (screen.images as? LoomPeerAvatarSource)?.update([peer]); screen.environment = InputDataUIHooks.shared.loomEnvironment(arguments.native("theme") ?? theme)
        let location: String? = if case let .peer(id)? = context.globalLocationId { String(id.toInt64()) } else { nil }
        let status = BoostStatusFacts(level: boosts.level, count: boosts.boosts, floor: boosts.currentLevelBoosts, next: boosts.nextLevelBoosts, boosted: boosts.boostedByMe,
                                      slots: (myStatus?.boosts ?? []).map { .init(id: $0.slot, peerId: $0.peer.map { String($0.id.toInt64()) }) })
        let facts = BoostOverviewFacts(
            peer: .init(id: String(peer.id.toInt64()), channelId: String(peer.id.id._internalGetInt64Value()), username: peer.addressName, title: peer.displayTitle,
                        compactTitle: peer.compactDisplayTitle, group: peer.isGroup || peer.isSupergroup, creator: peer.groupAccess.isCreator),
            target: source.facts, location: location, infoOnly: arguments.native("infoOnly") ?? false, onlyFeatures: arguments.native("onlyFeatures") ?? false,
            linkPrefix: context.meUrlPrefix, colorLevels: context.peerNameColors.displayOrder.map { context.peerNameColors.nameColorsChannelMinRequiredBoostLevel[$0] })
        screen.state.merge(["status": status.loomValue, "facts": facts.loomValue]) { $1 }
    }
}

extension LoomCall {
    func window(in context: any AccountContextProtocol) -> PlatformWindow {
        (origin as? PlatformHost)?.hostWindow as? HandlerWindow ?? context.window
    }
}

private struct BoostStatusFacts: LoomEncodableRecord {
    struct Slot: Encodable { let id: Int32, peerId: String? }
    let level, count, floor: Int, next: Int?, boosted: Bool, slots: [Slot]
}

private struct BoostOverviewFacts: LoomEncodableRecord {
    struct Peer: Encodable { let id, channelId: String, username: String?, title, compactTitle: String, group, creator: Bool }
    struct Target: Encodable { let kind: String, amount: Int32 }
    let peer: Peer, target: Target, location: String?, infoOnly, onlyFeatures: Bool, linkPrefix: String, colorLevels: [Int32?]
}

private extension BoostChannelSource {
    var facts: BoostOverviewFacts.Target {
        let (kind, amount): (String, Int32) = switch self {
        case let .nameColor(v): ("nameColor", v) case let .nameIcon(v): ("nameIcon", v) case let .profileColor(v): ("profileColor", v)
        case let .profileIcon(v): ("profileIcon", v) case let .emojiStatus(v): ("emojiStatus", v) case let .emojiPack(v): ("emojiPack", v)
        case let .wallpaper(v): ("wallpaper", v) case let .autotranslation(v): ("autotranslation", v) case let .noAds(v): ("noAds", v)
        case let .unblockText(v): ("unblockText", v) case let .unblockSlowmode(v): ("unblockSlowmode", v)
        case .reactions: ("reactions", 0) case .basic: ("basic", 0) case .story: ("story", 0) case .wearStatus: ("wearStatus", 0)
        }
        return .init(kind: kind, amount: amount)
    }
}
