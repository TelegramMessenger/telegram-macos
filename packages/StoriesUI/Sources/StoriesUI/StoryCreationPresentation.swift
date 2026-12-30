import PlatformServices
import Foundation
import InputDataUI
import TelegramContext
import TelegramCore
import TelegramTheme
import LoomUI

func showStoryCreator(context: any AccountContextProtocol, window: PlatformWindow, source: PlatformHost? = nil, sender: EnginePeer.Id? = nil) {
    let existing = LoomModals.controllers(in: window).contains {
        ($0 as? LoomScreenModal)?.screen.screenId == "stories.creation"
    }
    guard !existing, let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return }
    let initialSize = window.contentHost?.frame.size ?? CGSize(width: 420, height: 700)
    let bundle = StoryCreationSurface.make(context: context, initialSender: sender.map { String($0.toInt64()) } ?? "", initialSize: initialSize)
    LoomModalMorphContext.withSource(host: source) {
        guard let modal = LoomScreens.modal("stories.creation", environment: environment, account: context, state: ["session": .string(bundle.key)],
            native: ["libraries": bundle.libraries, "media": bundle.media, "layers": bundle.layers, "images": bundle.images]) else { return }
        _ = modal.screen.hostObject("page") { bundle.page }
        modal.screen.onPublish = { [weak screen = modal.screen] in bundle.publish($0, screen?.loomView) }
        modal.screen.onEvent = { event, values in
            if event == "viewport", values.count == 2, let width = values[0].asDouble, let height = values[1].asDouble {
                bundle.resizeViewport(CGSize(width: width, height: height))
            }
        }
        LoomScreens.present(modal, for: window, style: .fade)
    }
}
