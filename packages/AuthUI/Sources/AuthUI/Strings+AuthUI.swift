import Foundation
import Localization

enum L {
    enum login {
        static var anonymousNumbers: String { Localization.translate(key: "Login.AnonymousNumbers", hash: 0x1403585bb3917872) }
    }

    enum proxy {
        static var forceEnableConnect: String { Localization.translate(key: "Proxy.ForceEnable.Connect", hash: 0xb559de623c98be7b) }
        static var forceEnableMTPDesc: String { Localization.translate(key: "Proxy.ForceEnable.MTPDesc", hash: 0x656e2f5aab526e9f) }
        static var forceEnableText: String { Localization.translate(key: "Proxy.ForceEnable.Text", hash: 0x7c48b8ea74b7b1f7) }
    }

    enum proxySettings {
        static var title: String { Localization.translate(key: "ProxySettings.Title", hash: 0x699d400e91372131) }
        static var webWarningText: String { Localization.translate(key: "ProxySettings.Web.Warning.Text", hash: 0x1163c3e94ba0d011) }
    }
}
