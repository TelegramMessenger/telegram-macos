import InputDataUI
import Postbox
import TelegramContext
import TGUIKit

public func CommunityListLoomController<Context: AccountContextProtocol>(_ context: Context, communityId: PeerId) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = CommunityListLoomLibrary.make(context: context, communityId: communityId)
    let controller = LoomScreens.make(.bundled(id: "chatlist.community", bundle: .module), environment: environment, account: context,
                                      state: ["headerInset": .double(Double(NavigationBarView.contentTopInset.top))],
                                      libraries: screen.libraries, images: screen.images) as? LoomScreenController
    controller?.observe("title") { [weak controller] title in
        controller?.titleText = title.asString.flatMap { $0.isEmpty ? nil : $0 }
    }
    return controller
}
