import Cocoa
import InputDataUI
import TelegramContext
import TGUIKit

public func ChatListFiltersListController(context: any AccountContextProtocol, environment: SidebarUIEnvironment) -> ViewController {
    guard let loom = (context as? LoomUIContextProviding)?.loomUI else { return ViewController() }
    let images = ChatListFiltersImages(environment: environment, fallback: (context as? LoomUIContextProviding)?.loomImages)
    let screen = LoomScreens.make(.bundled(id: "settings.folders", bundle: .module), environment: ChatListFiltersLoomLibrary.controlEnvironment(loom), account: context, libraries: ChatListFiltersLoomLibrary.make(context: context, environment: environment, images: images), images: images)
    return screen ?? ViewController()
}
