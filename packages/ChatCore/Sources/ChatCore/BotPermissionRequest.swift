import InputDataUI
import LoomAppKit
import InAppSettings
import Localization

extension FastSettings {
    static func requstPermission(with permission: BotPemissionKey, success: @escaping()->Void) {
        let localizedHeader = _NSLocalizedString("Confirm.Header.\(permission.rawValue)")
        let localizedDesc = _NSLocalizedString("Confirm.Desc.\(permission.rawValue)")
        LoomAppUI.ask(localizedDesc, title: localizedHeader, for: mainWindow) { answer in
            guard answer.ok else { return }
            success()
        }
    }
}
