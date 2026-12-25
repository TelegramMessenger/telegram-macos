import FeatureNavigation
import Foundation
import InputDataUI
import Postbox
import SwiftSignalKit
import LoomCore; import LoomUI; import PlatformServices
import TelegramContext
import TelegramTheme
import TelegramUtils

public typealias BoostChannelSource = FeatureNavigation.BoostChannelSource

public enum BoostHooks {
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
