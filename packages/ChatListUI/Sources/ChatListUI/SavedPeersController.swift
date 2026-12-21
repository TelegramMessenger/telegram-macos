import InputDataUI
import TelegramContext

public func SavedPeersController(context: any AccountContextProtocol) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "chatlist.savedpeers", bundle: .module), environment: environment, account: context, title: " ", images: ChatListLoomRows.dialogAvatars(context)) as? LoomScreenController
}
