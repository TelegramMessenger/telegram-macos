import InputDataUI
import TelegramContext
import TelegramCore
import LoomAppKit

public enum ProxyLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("proxy.alert", bundle: .module)
        LoomScreenRegistry.registerScreen("proxy.list", bundle: .module) { _, arguments in
            guard let network = arguments.native("network", as: Network.self)
                ?? arguments.context?.account.network else { return nil }
            let pushController = arguments.native("pushController", as: ((LoomScreenHost) -> Void).self)
            let list = ProxyConnections(network: network, push: pushController)
            return LoomScreenConfiguration(state: ["measureButtons": .bool(LoomSkinHost.token("proxySettingsLayout", screen: "proxy.list") == 1)], libraries: settingsConfirmations(nil), configure: { controller in
                _ = (controller as? LoomScreenController)?.hostObject("proxy.connections") { list }
            })
        }
        LoomScreenRegistry.registerScreen("proxy.edit", bundle: .module) { _, arguments in
            let settings = arguments.native("settings", as: ProxyServerSettings.self)
            let type = arguments.native("type", as: ProxyType.self) ?? settings.map { ProxyType($0.connection) } ?? .socks5
            let draft = ProxyEditorDraft(settings: settings, type: type, prefill: arguments.native("prefill", as: ProxyServerSettings.self))
            var state = draft.state; state["measureButtons"] = .bool(LoomSkinHost.token("proxySettingsLayout", screen: "proxy.edit") == 1)
            return LoomScreenConfiguration(state: state, libraries: settingsConfirmations(nil), images: makeProxyQRImages(draft: draft), configure: { controller in
                _ = (controller as? LoomScreenController)?.hostObject("proxy.editor") { draft }
            })
        }
    }
}
