import InputDataUI
import Localization
import LoomCore

public enum ModelPreviewLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("model.viewer", bundle: .module) { _, arguments in
            guard let request = arguments.native("request", as: ModelViewerRequest.self) else {
                return nil
            }
            let screen = ModelViewerLoomLibrary.make(request)
            return LoomScreenConfiguration(
                state: [
                    "title": .string(request.fileName ?? L.model.viewerModalControllerModel),
                    "canOpen": .bool(request.canOpenExternally),
                    "canFinder": .bool(request.showInFinder != nil),
                    "canSave": .bool(request.saveAs != nil),
                ],
                libraries: screen.libraries,
                media: screen.media
            )
        }
    }
}
