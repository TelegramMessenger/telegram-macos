import InputDataUI
import Postbox
import TelegramContext
import TGUIKit

public func CommunityListLoomController<Context: AccountContextProtocol>(_ context: Context, communityId: PeerId) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = CommunityListLoomLibrary.make(context: context, communityId: communityId)
    let windowControlsInset = AppActions.perform(.chatListMainEffectiveNavigation, context, ())?.navigationBarLeftPosition ?? 0
    let controller = LoomScreens.make(.bundled(id: "chatlist.community", bundle: .module), environment: environment, account: context,
                                      state: ["windowControlsInset": .double(Double(windowControlsInset))],
                                      libraries: screen.libraries, layers: screen.layers, images: screen.images)
    controller?.bar = .init(height: 0)
    return controller
}
