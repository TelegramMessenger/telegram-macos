import InputDataUI
import LoomCore
import TelegramContext

func stickerPreviewLoomScreen(
    context: any AccountContextProtocol,
    environment: LoomUIEnvironment,
    preview: StickerPreviewLoomLibrary.Screen,
    onResult: ((Value) -> Void)? = nil
) -> LoomScreenController? {
    LoomScreens.make(
        .bundled(id: "media.stickerpreview", bundle: .module),
        environment: environment,
        account: context,
        state: preview.state,
        libraries: preview.libraries,
        media: preview.media,
        onResult: onResult
    ) as? LoomScreenController
}
