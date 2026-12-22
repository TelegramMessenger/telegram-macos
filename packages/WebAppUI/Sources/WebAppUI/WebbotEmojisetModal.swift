import InputDataUI
import TelegramContext
import TelegramCore
import TelegramTheme

enum EmojiSetResultStatus {
    case success
    case fail
}

func WebbotEmojisetModal(context: any AccountContextProtocol, bot: EnginePeer, file: TelegramMediaFile, completed: @escaping (EmojiSetResultStatus) -> Void) -> LoomScreenModal? {
    LoomScreens.modal("webapp.emojiset", context: context, state: [
        "botId": .string(String(bot.id.toInt64())), "accountId": .string(String(context.peerId.toInt64())),
        "emojiFileId": .string(String(file.fileId.id))
    ], onResult: { completed($0 == .bool(true) ? .success : .fail) })
}
