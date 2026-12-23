import InputDataUI
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import InAppSettings
import TelegramContext
import Localization

extension FastSettings {
    static func requstPermission(with permission: BotPemissionKey, in context: any AccountContextProtocol, success: @escaping()->Void) {
        let localizedHeader = _NSLocalizedString("Confirm.Header.\(permission.rawValue)")
        let localizedDesc = _NSLocalizedString("Confirm.Desc.\(permission.rawValue)")
        LoomAppUI.ask(localizedDesc, title: localizedHeader, for: context.window) { answer in
            guard answer.ok else { return }
            success()
        }
    }
}
