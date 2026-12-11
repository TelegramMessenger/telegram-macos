import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import ModalAlerts
import ProxyUtils

public func applyExternalProxy(_ server: ProxyServerSettings, accountManager: AccountManager<TelegramAccountManagerTypes>) {
    guard let context = ProxyHooks.shared.currentContext() else {
        return
    }

    let session = ProxyAlertSession(context: context, server: server)

    showModalAlert(for: context.window, data: session.initialData(), completion: { _ in
        session.finish()
        _ = updateProxySettingsInteractively(accountManager: accountManager, { current -> ProxySettings in
            return current.withAddedServer(server).withUpdatedActiveServer(server).withUpdatedEnabled(true)
        }).start()
    }, cancel: {
        session.finish()
    }, onDeinit: {
        session.finish()
    }, takeNewData: { update in
        session.takeUpdate(update)
    })
}
