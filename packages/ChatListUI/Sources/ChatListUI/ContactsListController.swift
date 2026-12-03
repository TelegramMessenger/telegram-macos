import InputDataUI
import SwiftSignalKit
import TelegramContext
import TGUIKit

func ContactsListController(context: any AccountContextProtocol, sort: Signal<PeerListState.ContactsSort, NoError>, navigation: @escaping () -> NavigationViewController?) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = ContactsListLoomLibrary.make(context: context, sort: sort, navigation: navigation)
    return LoomScreens.make(.bundled(id: "contacts.list", bundle: .module), environment: environment, account: context, libraries: screen.libraries, images: screen.images) as? LoomScreenController
}
