import Foundation

public enum WebProxyTransportError: Error {
    case unavailable
}

public final class WebProxyRawStream {
    public func write(_ data: Data) {
    }

    public func consumed(_ count: Int) {
    }

    public func close() {
    }
}

public final class WebProxyTransport {
    public static let shared = WebProxyTransport()

    public func apply(configuration: WebProxyConfiguration?) {
    }

    public func setCarrierDemand(_ token: AnyHashable, wanted: Bool) {
    }

    public func openRawStream(timeout: TimeInterval, queue: DispatchQueue, opened: @escaping () -> Void, received: @escaping (Data) -> Void, sent: @escaping (Int) -> Void, closed: @escaping (Error?) -> Void) -> WebProxyRawStream {
        queue.async {
            closed(WebProxyTransportError.unavailable)
        }
        return WebProxyRawStream()
    }
}
