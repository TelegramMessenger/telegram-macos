import InputDataUI
import TelegramContext
import TGUIKit

public func BusinessIntroController(context: any AccountContextProtocol) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = BusinessIntroLoomLibrary.make(context: context)
    return LoomScreens.make(.bundled(id: "business.intro", bundle: .module), environment: environment, account: context,
                            libraries: screen.libraries, media: screen.media, images: screen.images)
}
