import ClientNative
import Foundation

public final class WebProxyTransport {
    public static let shared = WebProxyTransport(want: pc_web_proxy_want)

    private let want: (Bool) -> Void
    private let lock = NSLock()
    private var holders = Set<AnyHashable>()

    init(want: @escaping (Bool) -> Void) {
        self.want = want
    }

    public func apply(configuration: WebProxyConfiguration?) {
        let address = Array((configuration?.bridgeAddress ?? "").utf8)
        pc_web_proxy_set(address, address.count)
    }

    public func setCarrierDemand(_ token: AnyHashable, wanted: Bool) {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if wanted {
            self.holders.insert(token)
        } else {
            self.holders.remove(token)
        }
        self.want(!self.holders.isEmpty)
    }
}

public extension WebProxyConfiguration {
    var bridgeAddress: String {
        return "https://\(self.host)\(self.base)?bridge=\(self.bridgeCapability())"
    }
}
