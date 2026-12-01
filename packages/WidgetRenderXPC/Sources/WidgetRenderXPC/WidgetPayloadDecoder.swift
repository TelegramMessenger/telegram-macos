import Foundation

@objc public protocol WidgetPayloadServiceXPC {
    func decodePayload(_ payload: Data, gzipOnly: Bool, reply: @escaping (String?) -> Void)
}

public final class WidgetPayloadDecoder {
    public static let maximumBytes = 4 * 1024 * 1024
    public static let shared = WidgetPayloadDecoder {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/WidgetService.xpc")
        guard let name = Bundle(url: url)?.bundleIdentifier else { return nil }
        return NSXPCConnection(serviceName: name)
    }

    private struct Request {
        let cost: Int
        let completion: (String?) -> Void
        var connection: NSXPCConnection?
    }

    private let queue = DispatchQueue(label: "org.telegram.WidgetPayload", qos: .userInitiated)
    private let lock = NSLock()
    private let factory: () -> NSXPCConnection?
    private var requests: [UUID: Request] = [:]
    private var bytes = 0

    public init(connectionFactory: @escaping () -> NSXPCConnection?) {
        factory = connectionFactory
    }

    deinit {
        for request in requests.values {
            request.connection?.invalidate()
            request.completion(nil)
        }
    }

    public func decode(_ payload: Data, gzipOnly: Bool = false, completion: @escaping (String?) -> Void) {
        let id = UUID()
        lock.lock()
        let admitted = !payload.isEmpty && payload.count <= Self.maximumBytes && requests.count < 64 && bytes <= 64 * 1024 * 1024 - payload.count
        if admitted {
            requests[id] = Request(cost: payload.count, completion: completion)
            bytes += payload.count
        }
        lock.unlock()
        guard admitted else {
            DispatchQueue.global(qos: .userInitiated).async { completion(nil) }
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            guard let connection = self.factory() else { self.finish(id, html: nil); return }
            self.lock.lock()
            self.requests[id]?.connection = connection
            self.lock.unlock()
            connection.remoteObjectInterface = NSXPCInterface(with: WidgetPayloadServiceXPC.self)
            connection.invalidationHandler = { [weak self] in self?.finish(id, html: nil) }
            connection.interruptionHandler = { [weak self] in self?.finish(id, html: nil) }
            connection.resume()
            let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in self?.finish(id, html: nil) } as? WidgetPayloadServiceXPC
            guard let proxy else { self.finish(id, html: nil); return }
            proxy.decodePayload(payload, gzipOnly: gzipOnly) { [weak self] html in
                self?.finish(id, html: html)
            }
            self.queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.finish(id, html: nil) }
        }
    }

    private func finish(_ id: UUID, html: String?) {
        lock.lock()
        let request = requests.removeValue(forKey: id)
        if let request { bytes -= request.cost }
        lock.unlock()
        guard let request else { return }
        request.connection?.invalidate()
        let valid = html.flatMap { !$0.isEmpty && $0.utf8.count <= Self.maximumBytes ? $0 : nil }
        DispatchQueue.global(qos: .userInitiated).async { request.completion(valid) }
    }
}
