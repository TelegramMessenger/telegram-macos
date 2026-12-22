import Foundation
import TelegramCore
import MtProtoKit
import FoundationUtils

public extension ProxySettings {
    func withUpdatedActiveServer(_ activeServer: ProxyServerSettings?) -> ProxySettings {
        return ProxySettings(enabled: self.enabled, servers: servers, activeServer: activeServer, useForCalls: self.useForCalls)
    }
}

private func proxyLinkValue(_ value: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

public extension ProxyServerSettings {
    var link: String {
        let prefix: String = switch self.connection {
        case .mtp: "proxy"
        case .socks5: "socks"
        case .web: "webproxy"
        }
        var link: String
        if case .web = self.connection {
            return webProxySettingsLink(self) ?? ""
        } else {
            link = "tg://\(prefix)?server=\(self.host)&port=\(self.port)"
        }
        switch self.connection {
        case let .mtp(secret):
            link += "&secret=\((secret as NSData).hexString)"
        case let .socks5(username, password):
            if let username = username {
                link += "&user=\(proxyLinkValue(username))"
            }
            if let password = password {
                link += "&pass=\(proxyLinkValue(password))"
            }
        case .web:
            break
        }
        return link
    }
    
    var isEmpty: Bool {
        if host.isEmpty {
            return true
        }
        if port == 0 {
            return true
        }
        switch self.connection {
        case let .mtp(secret):
            if secret.isEmpty {
                return true
            }
        case let .web(secret, path):
            let address = path.isEmpty ? host : "\(host)/\(path)"
            if parseWebProxySecret(webProxySecretString(secret)) == nil || canonicalWebProxyAddress(address) == nil {
                return true
            }
        default:
            break
        }
        return false
    }
}
