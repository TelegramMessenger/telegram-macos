import InputDataUI
import Postbox
import TelegramCore
import TelegramCoreBackend

func applyExternalProxy(_ server: ProxyServerSettings, accountManager _: AccountManager<TelegramAccountManagerTypes>) {
    guard let context = appDelegate?.currentContext else { return }
    LoomScreens.present("proxy.alert", context: context, state: ["server": LoomAppDataAccountBackend.proxyServerRecord(server)], style: .alert)
}
