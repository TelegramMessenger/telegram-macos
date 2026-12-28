import PlatformServices
import Foundation
import InputDataUI
import Postbox
import TelegramContext
import TelegramTheme
import LoomUI

func showStoryCreator(context: any AccountContextProtocol, window: PlatformWindow, source: PlatformHost? = nil, sender: PeerId? = nil) {
    let existing = LoomModals.controllers(in: window).contains {
        ($0 as? LoomScreenModal)?.screen.screenId == "stories.creation"
    }
    guard !existing, let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return }
    let initialSize = storyCreationInitialSize(for: window)
    let bundle = StoryCreationSurface.make(context: context, initialSender: sender.map { String($0.toInt64()) } ?? "", initialSize: initialSize)
    LoomModalMorphContext.withSource(host: source) {
        guard let modal = LoomScreens.modal("stories.creation", environment: environment, account: context, state: ["session": .string(bundle.key)],
            native: ["libraries": bundle.libraries, "media": bundle.media, "layers": bundle.layers, "images": bundle.images]) else { return }
        if initialSize.width > 0, initialSize.height > 0 {
            modal.modalFrame.size = initialSize
        }
        modal.screen.onPublish = { [weak screen = modal.screen] in bundle.publish($0, screen?.loomView) }
        modal.screen.onEvent = { event, values in
            if event == "viewport", values.count == 2, let width = values[0].asDouble, let height = values[1].asDouble {
                bundle.resizeViewport(CGSize(width: width, height: height))
            }
        }
        LoomScreens.present(modal, for: window, style: .fade)
    }
}

private func storyCreationInitialSize(for window: PlatformWindow) -> CGSize {
    let size = window.contentHost?.frame.size ?? window.frame.size
    return size.width > 0 && size.height > 0 ? size : CGSize(width: 420, height: 700)
}
