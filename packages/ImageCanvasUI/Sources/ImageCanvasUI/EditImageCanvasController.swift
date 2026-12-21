import Foundation
import CoreGraphics
import InputDataUI
import TelegramContext
import TelegramTheme
import LoomAppKit

extension ImageCanvasLoomScreens {
    static func drawing(_ args: LoomScreenArguments, paint: (LoomScreenArguments) -> (EditedImageData, EditImageCanvasOptions)?) -> LoomScreenConfiguration? {
        let appearance = TelegramThemeHooks.shared.darkAppearance()
        guard let image: CGImage = args.native("image"), let base = InputDataUIHooks.shared.loomEnvironment(appearance) else { return nil }
        let preview = paint(args)
        let options = preview?.1 ?? args.native("options") ?? EditImageCanvasOptions()
        let canvas = EditImageCanvasLoomLibrary.make(image: image,
            actions: preview?.0.paintings ?? args.native("actions") ?? [], entities: preview?.0.entities ?? args.native("entities") ?? [],
            context: args.context, updatedImage: args.native("updated") ?? { _, _ in }, closeHandler: args.native("close") ?? {}, options: options)
        var configuration = canvas.configuration
        configuration.environment = EditImageCanvasLoomLibrary.environment(base)
        configuration.presentation = appearance
        if options.embeddedInStory {
            configuration.modal = nil
            configuration.configure = { content in
                guard let screen = content as? LoomScreenController else { return }
                canvas.session.connect(screen)
                screen.isEmbeddedPage = true
            }
        }
        return configuration
    }
}
