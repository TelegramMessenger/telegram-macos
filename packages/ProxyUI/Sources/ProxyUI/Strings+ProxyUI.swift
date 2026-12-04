import Foundation
import Localization

enum L {
    enum connectingStatus {
        static var connecting: String { Localization.translate(key: "ConnectingStatus.connecting", hash: 0x11bbbdbf8dd5c0a8) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
    }

    enum proxy {
        static func alertPing(_ p1: String) -> String { Localization.translate(key: "Proxy.Alert.Ping", hash: 0x682e717b7c506884, [p1]) }
        static var checkStatus: String { Localization.translate(key: "Proxy.CheckStatus", hash: 0x44c1224b97154026) }
        static var forceEnableConnect: String { Localization.translate(key: "Proxy.ForceEnable.Connect", hash: 0xb559de623c98be7b) }
        static var forceEnableMTPDesc: String { Localization.translate(key: "Proxy.ForceEnable.MTPDesc", hash: 0x656e2f5aab526e9f) }
        static var forceEnableText: String { Localization.translate(key: "Proxy.ForceEnable.Text", hash: 0x7c48b8ea74b7b1f7) }
        static var password: String { Localization.translate(key: "Proxy.Password", hash: 0xa2e25374846796ae) }
        static var port: String { Localization.translate(key: "Proxy.Port", hash: 0x958047448167282f) }
        static var proceed: String { Localization.translate(key: "Proxy.Proceed", hash: 0x81328da848ab09ff) }
        static var server: String { Localization.translate(key: "Proxy.Server", hash: 0x3b12e2310a0eed17) }
        static var status: String { Localization.translate(key: "Proxy.Status", hash: 0x3535ce49301fc5a6) }
        static var username: String { Localization.translate(key: "Proxy.Username", hash: 0x5bc71ca023e3ce2e) }
        static var warning: String { Localization.translate(key: "Proxy.Warning", hash: 0x7f75de71fc1a2324) }
        static var warningInfo: String { Localization.translate(key: "Proxy.WarningInfo", hash: 0xbe15c7b1cf3e34ff) }
    }

    enum proxySettings {
        static var addProxy: String { Localization.translate(key: "ProxySettings.AddProxy", hash: 0xd2074b47b313efa3) }
        static var connectionHeader: String { Localization.translate(key: "ProxySettings.ConnectionHeader", hash: 0x78cdb0f70a5ba162) }
        static var copyLink: String { Localization.translate(key: "ProxySettings.CopyLink", hash: 0x2828be9f4e7c69fe) }
        static var credentialsHeader: String { Localization.translate(key: "ProxySettings.CredentialsHeader", hash: 0xce3c665b19b8e94f) }
        static var enable: String { Localization.translate(key: "ProxySettings.Enable", hash: 0x9d0621e53cc0ba6c) }
        static var incorrectSecret: String { Localization.translate(key: "ProxySettings.IncorrectSecret", hash: 0xef56b9d56ef326d6) }
        static func itemAvailable(_ p1: String) -> String { Localization.translate(key: "ProxySettings.Item.Available", hash: 0x7341f321c321a1a2, [p1]) }
        static var itemChecking: String { Localization.translate(key: "ProxySettings.Item.Checking", hash: 0xe37a27b58adba352) }
        static var itemConnected: String { Localization.translate(key: "ProxySettings.Item.Connected", hash: 0x54b571e901378170) }
        static func itemConnectedPing(_ p1: String) -> String { Localization.translate(key: "ProxySettings.Item.ConnectedPing", hash: 0xe03b36ffe9682f38, [p1]) }
        static var itemNeverConnected: String { Localization.translate(key: "ProxySettings.Item.NeverConnected", hash: 0xb27af85539786be6) }
        static var mtp: String { Localization.translate(key: "ProxySettings.MTP", hash: 0x1cfffe96d99de3a4) }
        static var mtpSponsor: String { Localization.translate(key: "ProxySettings.Mtp.Sponsor", hash: 0xe97ca149c5c06a8b) }
        static var password: String { Localization.translate(key: "ProxySettings.Password", hash: 0x3dc8f827354a0c44) }
        static var port: String { Localization.translate(key: "ProxySettings.Port", hash: 0xe5ed63c3b0315ed0) }
        static var qrText: String { Localization.translate(key: "ProxySettings.QR.Text", hash: 0x8dcf266b37bdb25d) }
        static var secret: String { Localization.translate(key: "ProxySettings.Secret", hash: 0x1e79046d3f531a39) }
        static var server: String { Localization.translate(key: "ProxySettings.Server", hash: 0x8d730b86cba55a39) }
        static var socks5: String { Localization.translate(key: "ProxySettings.Socks5", hash: 0xe2d58db1c51113d6) }
        static var title: String { Localization.translate(key: "ProxySettings.Title", hash: 0x699d400e91372131) }
        static var type: String { Localization.translate(key: "ProxySettings.Type", hash: 0x7c1ae3b5f7f562ec) }
        static var useForCalls: String { Localization.translate(key: "ProxySettings.UseForCalls", hash: 0xd1926bc7d7ad70e4) }
        static var username: String { Localization.translate(key: "ProxySettings.Username", hash: 0x5b988a05e3d6dcac) }
        static var web: String { Localization.translate(key: "ProxySettings.WEB", hash: 0x51f3894bf36e0b9c) }
        static var webFixedPort: String { Localization.translate(key: "ProxySettings.Web.FixedPort", hash: 0x816134733704d9e7) }
        static var webInvalidHost: String { Localization.translate(key: "ProxySettings.Web.InvalidHost", hash: 0xdb9b53e8799843ea) }
        static var webInvalidSecret: String { Localization.translate(key: "ProxySettings.Web.InvalidSecret", hash: 0x4d8b25d0232c5df5) }
        static var webNotTested: String { Localization.translate(key: "ProxySettings.Web.NotTested", hash: 0x260a876ffdb22db8) }
        static var webWarningEnable: String { Localization.translate(key: "ProxySettings.Web.Warning.Enable", hash: 0x1f9f4ece6e7d1437) }
        static var webWarningText: String { Localization.translate(key: "ProxySettings.Web.Warning.Text", hash: 0x1163c3e94ba0d011) }
        static var webWarningTitle: String { Localization.translate(key: "ProxySettings.Web.Warning.Title", hash: 0x93a7d114d5a1f1bd) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum voiceOver {
        static var commonDelete: String { Localization.translate(key: "VoiceOver.Common.Delete", hash: 0x3498d28c1a529313) }
        static var commonInfo: String { Localization.translate(key: "VoiceOver.Common.Info", hash: 0xa0a7947335b909fa) }
        static var commonQRCode: String { Localization.translate(key: "VoiceOver.Common.QRCode", hash: 0x5414db2d26ba252c) }
    }
}
