import AlertsUI
import AppKit
import Localization
import LoomCore
import LoomTelegram
import TelegramContext
import TelegramUtils
import TGUIKit

enum LogoutLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.ui])
        libraries.implementAsync("ui.confirm") { [weak fallbackWindow = context.window] args, call in
            guard args.count >= 2, let window = ((call.origin as? NSView)?.window as? Window) ?? fallbackWindow else {
                call.reply(.bool(false))
                return
            }
            let title = args[0] == .null ? appName : args[0].text
            let button = args.count > 2 && !args[2].text.isEmpty ? args[2].text : L.alert.ok
            let cancel = args.count > 4 && !args[4].text.isEmpty ? args[4].text : L.alert.cancel
            var data = ModalAlertData(title: title, info: args[1].text, ok: button, mode: .confirm(text: cancel, isThird: false))
            data.isDestructive = args.count > 3 && args[3].isTruthy
            _ = showDismissableModalAlert(for: window, data: data, layout: .init(horizontalInset: 0, usesFullHeaderInset: true),
                completion: { _ in call.reply(.bool(true)) }, cancel: { call.reply(.bool(false)) }, onDeinit: { call.reply(.bool(false)) })
        }
        libraries.implementAsync("ui.choose") { [weak fallbackWindow = context.window] args, call in
            guard args.count >= 2, let window = ((call.origin as? NSView)?.window as? Window) ?? fallbackWindow else {
                call.reply(.null)
                return
            }
            let option = args[1].text.isEmpty ? nil : args[1].text
            let title = args.count > 2 && !args[2].text.isEmpty ? args[2].text : appName
            let data = ModalAlertData(title: title, info: args[0].text, ok: L.alert.ok,
                mode: .confirm(text: option ?? L.alert.cancel, isThird: option != nil))
            _ = showDismissableModalAlert(for: window, data: data, layout: .init(horizontalInset: 0, usesFullHeaderInset: true),
                completion: { result in call.reply(.int(result.selected[0] == true ? 1 : 0)) },
                cancel: { call.reply(.null) }, onDeinit: { call.reply(.null) })
        }
        return libraries
    }
}
