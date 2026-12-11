import Foundation
import InputDataUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore

public extension AppAction where Input == (NavigationViewController?, ChatLocation), Output == Void {
    static var composeNavigateToChat: Self { .init("compose.navigateToChat") }
}

public extension AppAction where Input == (PeerId, Bool, Bool), Output == (controller: ViewController, completion: Signal<PeerId?, NoError>)? {
    static var composeMakeChannelVisibilityController: Self { .init("compose.makeChannelVisibilityController") }
}

public extension AppAction where Input == PeerId, Output == ViewController {
    static var composeMakeChatController: Self { .init("compose.makeChatController") }
}

public extension AppAction where Input == (URL, (URL) -> Void, () -> Void, (ModalViewController?) -> Void), Output == Void {
    static var composeCropSquareCirclePhoto: Self { .init("compose.cropSquareCirclePhoto") }
}

public extension AppAction where Input == (Window, String, [PeerId]), Output == Signal<[PeerId], NoError> {
    static var composeSelectModalPeers: Self { .init("compose.selectModalPeers") }
}

public extension AppAction where Input == (String, String, Set<PeerId>, ([PeerId]) -> Void), Output == ViewController? {
    static var composeMakeNewGroupSelectPeersController: Self { .init("compose.makeNewGroupSelectPeersController") }
}

public enum ComposeLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("compose.channel_intro", bundle: .module) { _, arguments in
            let onNext = arguments.native("onNext", as: (() -> Void).self) ?? {}
            return ChannelIntroLoomLibrary.make(onNext: onNext)
        }
    }
}
