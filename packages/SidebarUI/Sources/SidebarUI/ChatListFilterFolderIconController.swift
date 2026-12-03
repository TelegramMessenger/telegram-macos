import Cocoa
import InputDataUI
import LocalAnimations
import TelegramContext
import TGUIKit

func ChatListFilterFolderIconController(_ context: any AccountContextProtocol, environment: SidebarUIEnvironment, select: @escaping (FolderIcon) -> Void) -> ViewController? {
    guard let loom = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let session = ChatListFolderIconLoomLibrary(context: context, environment: environment, select: select)
    let screen = LoomScreens.make(.bundled(id: "settings.folders.icon", bundle: .module), environment: loom, account: context, libraries: session.libraries, images: session.images, meta: session.meta)
    session.attach(screen)
    return screen
}
