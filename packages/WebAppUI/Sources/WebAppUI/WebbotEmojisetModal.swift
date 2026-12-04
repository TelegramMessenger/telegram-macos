import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore
import TGUIKit

public enum EmojiSetResultStatus {
    case success
    case fail
}

public func WebbotEmojisetModal(context: any AccountContextProtocol, bot: EnginePeer, file: TelegramMediaFile, completed: @escaping (EmojiSetResultStatus) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "webapp.emojiset", bundle: .module),
        environment: environment,
        account: context,
        libraries: WebbotEmojiSetLoomLibrary.make(context: context, bot: bot, file: file),
        buttonTheme: WebbotEmojiSetLoomLibrary.buttonTheme,
        onResult: { completed($0 == .bool(true) ? .success : .fail) }
    ) as? ModalViewController
}
