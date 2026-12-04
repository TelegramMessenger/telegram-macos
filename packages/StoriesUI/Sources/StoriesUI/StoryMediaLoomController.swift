import InputDataUI
import LoomCore
import LoomUI
import TelegramContext

func StoryMediaLoomController(id: String, context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil, libraries: LoomLibraries, media: LoomNativeControlFactory? = nil, images: LoomImageSource? = nil) -> LoomScreenController? {
    guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: id, bundle: .module), environment: environment, account: context, libraries: libraries, media: media, images: images) as? LoomScreenController
}
