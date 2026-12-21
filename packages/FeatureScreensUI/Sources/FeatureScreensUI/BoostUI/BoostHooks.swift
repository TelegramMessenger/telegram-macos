import Cocoa
import FeatureNavigation
import InputDataUI
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramTheme
import TelegramUtils

public typealias BoostChannelSource = FeatureNavigation.BoostChannelSource

public struct BoostGiveawayChooseRandomlyItem { public let title: String, color: NSColor, icon: CGImage, action: () -> Void }

public struct BoostHooks {
    public var selectGiveawayRecipients: (Window, any AccountContextProtocol, PeerId, String, Set<PeerId>, BoostGiveawayChooseRandomlyItem?) -> Signal<[PeerId], NoError> = { _, _, _, _, _, _ in .complete() }
    public var selectGiveawayChannel: (Window, any AccountContextProtocol, Bool, [PeerId], String) -> Signal<[PeerId], NoError> = { _, _, _, _, _ in .complete() }
    public init() {}
    private static var _shared: BoostHooks?
    public static let placeholder = BoostHooks()
    public static var shared: BoostHooks {
        if let value = _shared { return value }
        assertionFailure("BoostHooks.install must be called before the boost screens are used")
        return .placeholder
    }

    public static func install(_ hooks: BoostHooks) {
        assert(Thread.isMainThread, "BoostHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static func installFeatureInfoAction() {
        AppActions.register(.featureShowBoostInfo) { context, input in
            let (window, peer, boosts, myStatus, source, presentation) = input
            let boostSource: BoostChannelSource = switch source {
            case .story: .story
            case .reactions: .reactions
            }
            LoomScreens.present("boosts.overview", context: context, native: ["peer": peer, "boosts": boosts, "myStatus": myStatus as Any, "infoOnly": true, "source": boostSource, "theme": presentation ?? theme], window: window)
        }
    }
}
