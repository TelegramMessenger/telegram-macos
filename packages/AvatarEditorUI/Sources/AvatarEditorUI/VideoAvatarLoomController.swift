import InputDataUI
import TelegramContext
import TGUIKit

func videoAvatarLoomController(context: any AccountContextProtocol, configuration: VideoAvatarLoomLibrary.Configuration) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "avatar.video", bundle: .module),
        environment: environment,
        account: context,
        state: configuration.state,
        libraries: configuration.libraries,
        media: configuration.media,
        layers: configuration.layers,
        images: configuration.images,
        meta: configuration.meta,
        onResult: configuration.onResult
    ) as? ModalViewController
}
