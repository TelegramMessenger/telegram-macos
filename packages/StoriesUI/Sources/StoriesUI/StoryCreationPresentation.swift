import FeatureNavigation
import PlatformServices
import Foundation
import InputDataUI
import TelegramContext
import TelegramCore
import TelegramTheme

func showStoryCreator(context: any AccountContextProtocol, window: PlatformWindow, source: PlatformHost? = nil, sender: EnginePeer.Id? = nil, files: [String] = []) {
    guard !LoomModals.controllers(in: window).contains(where: { ($0 as? LoomScreenModal)?.screen.screenId == "stories.creation" }), let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return }
    if files.isEmpty, LoomSkinHost.token("storyFilesFirst", screen: "stories.creation") == 1 {
        return FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + FeatureFilePanelsHooks.videoExts, for: window) { paths in
            if let paths, !paths.isEmpty { showStoryCreator(context: context, window: window, source: source, sender: sender, files: paths) }
        }
    }
    let bundle = StoryCreationSurface.make(context: context, initialSender: sender.map { String($0.toInt64()) } ?? "")
    LoomModalMorphContext.withSource(host: source) {
        guard let modal = LoomScreens.modal("stories.creation", environment: environment, account: context, state: ["session": .string(bundle.key)],
            native: ["libraries": bundle.libraries, "media": bundle.media, "layers": bundle.layers, "images": bundle.images]) else { return }
        _ = modal.screen.hostObject("page") { bundle.page }
        modal.screen.onPublish = { [weak screen = modal.screen] in bundle.publish($0, screen?.platformView) }
        modal.screen.onEvent = { event, values in
            guard event == "viewport", values.count == 2, let width = values[0].asDouble, let height = values[1].asDouble else { return }
            bundle.resizeViewport(CGSize(width: width, height: height))
        }
        bundle.page.selectFiles(files.map { URL(fileURLWithPath: $0) })
        LoomScreens.present(modal, for: window, style: .fade)
    }
}
