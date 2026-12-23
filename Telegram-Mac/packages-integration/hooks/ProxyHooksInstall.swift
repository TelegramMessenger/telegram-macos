import AuthUI
import InputDataUI
import LoomAppKit
import Postbox
import TelegramCore
import TelegramCoreBackend

func applyExternalProxy(_ server: ProxyServerSettings, accountManager: AccountManager<TelegramAccountManagerTypes>) {
    guard let context = appDelegate?.currentContext else {
        guard LoomAppDataAccountBackend.acceptsProxy(server) else { return }
        confirmProxyBeforeSignIn(server, for: mainWindow) { LoomAppDataAccountBackend.connectProxy(server, accountManager: accountManager) }
        return
    }
    LoomScreens.present("proxy.alert", context: context, state: ["server": LoomAppDataAccountBackend.proxyServerRecord(server)], style: .alert)
}
