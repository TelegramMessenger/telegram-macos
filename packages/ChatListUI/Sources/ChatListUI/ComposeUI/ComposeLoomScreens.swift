import Foundation
import InputDataUI
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext

public extension AppAction where Input == (LoomNavigationHost?, ChatLocation), Output == Void {
    static var composeNavigateToChat: Self { .init("compose.navigateToChat") }
}

public extension AppAction where Input == (PeerId, Bool, Bool), Output == (controller: LoomScreenHost, completion: Signal<PeerId?, NoError>)? {
    static var composeMakeChannelVisibilityController: Self { .init("compose.makeChannelVisibilityController") }
}

public extension AppAction where Input == PeerId, Output == LoomScreenHost {
    static var composeMakeChatController: Self { .init("compose.makeChatController") }
}

public extension AppAction where Input == (URL, (URL) -> Void, () -> Void, (ModalPresentable?) -> Void), Output == Void {
    static var composeCropSquareCirclePhoto: Self { .init("compose.cropSquareCirclePhoto") }
}

public extension AppAction where Input == (String, String, Set<PeerId>, ([PeerId]) -> Void), Output == LoomScreenHost? {
    static var composeMakeNewGroupSelectPeersController: Self { .init("compose.makeNewGroupSelectPeersController") }
}

public enum ComposeLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("compose.createbot", bundle: .module, requiresAccount: true) { environment, _ in
            LoomScreenConfiguration(environment: InputDataUIHooks.shared.hostingInputSuffixText(environment, "bot_username"))
        }
        LoomScreenRegistry.register("compose.channel_intro", bundle: .module)
    }
}
