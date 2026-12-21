import InputDataUI
import TelegramContext
import TelegramCore
import LoomAppKit
import TelegramTheme

enum EmojiSetResultStatus {
    case success
    case fail
}

func WebbotEmojisetModal(context: any AccountContextProtocol, bot: EnginePeer, file: TelegramMediaFile, completed: @escaping (EmojiSetResultStatus) -> Void) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let account = context.myPeer
    let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(10) })
    if let account { avatars.update([account]) }
    return LoomScreens.make(
        .bundled(id: "webapp.emojiset", bundle: .module),
        environment: environment,
        account: context,
        state: ["preview": .record([
            "bot": WebAppLoomPeer.model(bot._asPeer()),
            "emojiFileId": .int(Int(file.fileId.id)),
            "account": account.map(WebAppLoomPeer.model) ?? .null,
            "avatar": account.map { .string(LoomPeerAvatars.name($0.id)) } ?? .null
        ])],
        images: avatars,
        buttonTheme: { .init(listBackground: theme.colors.background) },
        onResult: { completed($0 == .bool(true) ? .success : .fail) }
    ) as? LoomScreenModal
}
