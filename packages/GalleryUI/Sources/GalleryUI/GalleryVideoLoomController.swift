import TGUIKit
import TelegramContext
import InputDataUI

func galleryVideoLoomController(context: any AccountContextProtocol, video: GalleryVideoLoomLibrary, environment: LoomUIEnvironment? = nil) -> ViewController? {
    guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let scope = video.make()
    return LoomScreens.make(
        .bundled(id: "gallery.video", bundle: .module),
        environment: environment,
        account: context,
        libraries: scope.libraries,
        images: scope.images,
        hostTextRegistry: video.clocks.registry
    )
}
