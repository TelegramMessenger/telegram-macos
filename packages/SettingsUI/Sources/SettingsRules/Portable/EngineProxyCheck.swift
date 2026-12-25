import ClientNative
import Foundation
import NetworkPrimitives
import SwiftSignalKit
import TelegramCore
import WebProxyTransport

public extension ProxyCheckWatch {
    static func engineCheck(_ network: Network) -> Check {
        { server in
            Signal { subscriber in
                Thread.detachNewThread {
                    let datacenter = network.datacenterId, testing = network.context.isTestingEnvironment
                    subscriber.putNext(ask(server, datacenter: datacenter + (testing ? 10_000 : 0), at: network.context.addressSetForDatacenter(withId: datacenter)))
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
    }

    internal static func goal(_ addresses: MTDatacenterAddressSet) -> String? {
        let known = addresses.addressList.compactMap { $0 as? MTDatacenterAddress }
        guard let datacenter = known.first(where: { !$0.isIpv6() }) ?? known.first, let ip = datacenter.ip else { return nil }
        return datacenter.isIpv6() ? "[\(ip)]:\(datacenter.port)" : "\(ip):\(datacenter.port)"
    }

    internal static func ask(_ server: ProxyServerSettings, datacenter: Int, at addresses: MTDatacenterAddressSet) -> ProxyCheckResult {
        guard let address = goal(addresses).map({ Array($0.utf8) }) else { return .fails(.telegram) }
        var (kind, place, user, key) = (Int32(0), server.host, [UInt8](), [UInt8]())
        switch server.connection {
        case let .socks5(name, password): (user, key) = (Array((name ?? "").utf8), Array((password ?? "").utf8))
        case let .mtp(secret): (kind, key) = (1, [UInt8](secret))
        case let .web(secret, path): (kind, key, place) = (2, [UInt8](secret), WebProxyConfiguration(host: server.host, path: path, secret: secret)?.bridgeAddress ?? "")
        }
        return ProxyCheckResult(answer: pc_proxy_check(kind, Array(place.utf8), place.utf8.count, UInt16(clamping: server.port), user, user.count, key, key.count,
                                                       Int16(clamping: datacenter), address, address.count))
    }
}
