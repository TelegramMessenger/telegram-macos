import InputDataUI
import Postbox
import TelegramContext
import LoomAppKit

public func CommunityListLoomController<Context: AccountContextProtocol>(_ context: Context, communityId: PeerId) -> LoomScreenHost? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let dialogs = CommunityDialogs(context: context, id: communityId)
    let windowControlsInset = AppActions.perform(.chatListMainEffectiveNavigation, context, ())?.navigationBarLeftPosition ?? 0
    let controller = LoomScreens.make(.bundled(id: "chatlist.community", bundle: .module), environment: environment, account: context,
                                      state: ["windowControlsInset": .double(Double(windowControlsInset)), "titleActionWidth": .int(LoomSkinHost.chat?.titleActionWidth ?? 0)],
                                      images: ChatListLoomRows.dialogAvatars(context)) as? LoomScreenController
    _ = controller?.hostObject("communityDialogs") { dialogs }
    controller?.barHeight = 0
    return controller
}
