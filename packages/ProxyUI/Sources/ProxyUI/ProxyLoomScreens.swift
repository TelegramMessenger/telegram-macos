import InputDataUI
import Localization
import LoomCore
import Postbox
import TelegramCore
import TGUIKit

public enum ProxyLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("proxy.list", bundle: .module) { _, arguments in
            guard let accountManager = arguments.native("accountManager", as: AccountManager<TelegramAccountManagerTypes>.self)
                ?? arguments.context?.sharedContext.accountManager,
                  let network = arguments.native("network", as: Network.self)
                ?? arguments.context?.account.network else {
                return nil
            }
            let pushController = arguments.native("pushController", as: ((ViewController) -> Void).self) ?? { _ in }
            let (libraries, disposable) = proxyListLibrary(accountManager: accountManager, network: network, pushController: pushController)
            return LoomScreenConfiguration(
                libraries: libraries,
                configure: { $0.onDeinit = { disposable.dispose() } }
            )
        }
        LoomScreenRegistry.registerScreen("proxy.edit", bundle: .module) { _, arguments in
            guard let accountManager = arguments.native("accountManager", as: AccountManager<TelegramAccountManagerTypes>.self)
                ?? arguments.context?.sharedContext.accountManager else {
                return nil
            }
            let settings = arguments.native("settings", as: ProxyServerSettings.self)
            let type = arguments.native("type", as: ProxyType.self) ?? settings.map { proxyType($0.connection) } ?? .socks5
            let draft = ProxyEditorDraft(settings: settings, type: type)
            let (libraries, disposable) = proxyEditorLibrary(accountManager: accountManager, settings: settings, draft: draft)
            return LoomScreenConfiguration(
                title: _NSLocalizedString(type.titleKey),
                state: draft.state,
                libraries: libraries,
                images: ProxyQRImages(draft: draft),
                configure: { $0.onDeinit = { disposable.dispose() } }
            )
        }
    }
}
