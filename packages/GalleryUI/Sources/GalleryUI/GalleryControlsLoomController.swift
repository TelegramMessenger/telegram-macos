import TGUIKit
import TelegramContext
import InputDataUI
import LoomUI

func galleryControlsLoomController(context: any AccountContextProtocol, controls: GalleryControlsLoomLibrary, environment: LoomUIEnvironment? = nil) -> ViewController? {
    guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let scope = controls.make()
    let controller = LoomScreens.make(.bundled(id: "gallery.controls", bundle: .module), environment: environment, account: context,
                                      libraries: scope.libraries, images: scope.images)
    let screen = controller as? LoomScreenController
    controls.attach { [weak screen] in screen?.loomView }
    return controller
}
