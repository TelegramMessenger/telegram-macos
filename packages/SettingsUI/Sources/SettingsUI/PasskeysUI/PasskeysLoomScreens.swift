import LoomTelegramAPI
import LoomCore
import SwiftSignalKit
import InputDataUI
import TelegramCore

final class PasskeyList: LoomBoundLibrary {
    let items: [TelegramPasskey]
    init?(_ arguments: LoomScreenArguments) { items = arguments.native("passkeys") ?? [] }
}

public enum PasskeysLoomScreens {
    public static func initial(_ call: LoomCall) -> [TelegramPasskey] {
        call.host(PasskeyList.self)?.items ?? []
    }

    public static func authorize(_ call: LoomCall, options: String) -> Signal<LoomPasskeyAuthorization, NoError> {
        guard #available(macOS 12.0, *), let screen = call.ownerScreen, let window = screen.window,
              call.host(PasskeyList.self) != nil else { return .single(.failed) }
        return RegistrationAuthorization.authorize(options, in: window)
    }
}
