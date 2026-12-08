import LoomCore
import LoomTelegram
import TelegramContext
import TelegramUtils

enum FrozenAccountLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let configuration = context.appConfiguration
        let appealURL = configuration.getStringValue("freeze_appeal_url", orElse: "https://t.me/spambot")
        let deadline = configuration.getGeneralValue("freeze_until_date", orElse: 0)
        let libraries = LoomLibraries([LoomTelegramLibraries.frozenAccount])
        libraries.implementSource("frozenAccount.deadline") { _, _, update in
            update(.int(Int(deadline)))
            return {}
        }
        libraries.implement("frozenAccount.formatDeadline") { args in
            guard let timestamp = args.first?.asInt, let date = Int32(exactly: timestamp) else { return .string("") }
            return .string(stringForFullDate(timestamp: date))
        }
        libraries.implementAction("frozenAccount.openAppeal") { [weak context] _, _ in
            guard let context else { return }
            AppActions.perform(.passkeysOpenAppealLink, context, appealURL)
        }
        return libraries
    }
}
