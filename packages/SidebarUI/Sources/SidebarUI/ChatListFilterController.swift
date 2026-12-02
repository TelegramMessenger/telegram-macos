import Cocoa
import InputDataUI
import Localization
import LoomCore
import TelegramContext
import TelegramCore
import TGUIKit

public func ChatListFilterController(context: any AccountContextProtocol, environment: SidebarUIEnvironment, filter: ChatListFilter, isNew: Bool = false) -> ViewController? {
    guard let loom = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let built = ChatListFilterLoomLibrary.make(context: context, environment: environment, filter: filter, isNew: isNew)
    return LoomScreens.make(.bundled(id: "settings.folders.folder", bundle: .module), environment: loom, account: context, title: isNew ? L.chatList.filterNewTitle : L.chatList.filterTitle, libraries: built.libraries, images: built.images)
}
