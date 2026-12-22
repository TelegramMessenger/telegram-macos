import Foundation
import WidgetRenderContract

@objc public protocol WidgetPayloadServiceXPC {
    func decodePayload(_ payload: Data, gzipOnly: Bool, reply: @escaping (String?) -> Void)
}

public final class WidgetPayloadDecoder {
    public static let maximumBytes = WidgetRenderLimits.maxPayloadBytes
    public static let shared = WidgetPayloadDecoder {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/WidgetService.xpc")
        guard let name = Bundle(url: url)?.bundleIdentifier else { return nil }
        return NSXPCConnection(serviceName: name)
    }

    private struct Request {
        let cost: Int
        let completion: (String?) -> Void
        var connectionId: ObjectIdentifier?
        var timeoutWork: DispatchWorkItem?
    }

    private let queue = DispatchQueue(label: "org.telegram.WidgetPayload", qos: .userInitiated)
    private let lock = NSLock()
    private let factory: () -> NSXPCConnection?
    private var connection: NSXPCConnection?
    private var requests: [UUID: Request] = [:]
    private var bytes = 0
    var timeoutInterval: TimeInterval = 5
    var timeoutWakeups = 0
    func syncState<T>(_ body: () -> T) -> T { queue.sync(execute: body) }

    public init(connectionFactory: @escaping () -> NSXPCConnection?) {
        factory = connectionFactory
    }

    deinit {
        connection?.invalidate()
        for request in requests.values {
            request.timeoutWork?.cancel()
            request.completion(nil)
        }
    }

    public func decode(_ payload: Data, gzipOnly: Bool = false, completion: @escaping (String?) -> Void) {
        let id = UUID()
        lock.lock()
        let admitted = !payload.isEmpty && payload.count <= Self.maximumBytes && requests.count < WidgetRenderLimits.maxPendingPayloads && bytes <= WidgetRenderLimits.maxPendingPayloadBytes - payload.count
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
            let activeConnection: NSXPCConnection
            if let existing = self.connection {
                activeConnection = existing
            } else {
                guard let created = self.factory() else { self.finish(id, html: nil); return }
                created.remoteObjectInterface = NSXPCInterface(with: WidgetPayloadServiceXPC.self)
                created.invalidationHandler = { [weak self, weak created] in self?.handleConnectionLost(created) }
                created.interruptionHandler = { [weak self, weak created] in self?.handleConnectionLost(created) }
                created.resume()
                self.connection = created
                activeConnection = created
            }
            let connectionId = ObjectIdentifier(activeConnection)
            self.lock.lock()
            self.requests[id]?.connectionId = connectionId
            self.lock.unlock()
            let proxy = activeConnection.remoteObjectProxyWithErrorHandler { [weak self, weak activeConnection] _ in
                self?.finish(id, html: nil)
                self?.handleConnectionLost(activeConnection)
            } as? WidgetPayloadServiceXPC
            guard let proxy else {
                self.finish(id, html: nil)
                self.handleConnectionLost(activeConnection)
                return
            }
            proxy.decodePayload(payload, gzipOnly: gzipOnly) { [weak self] html in
                self?.finish(id, html: html)
            }
            let timeoutWork = DispatchWorkItem { [weak self, weak activeConnection] in
                guard let self else { return }
                self.timeoutWakeups += 1
                self.finish(id, html: nil)
                self.handleConnectionLost(activeConnection)
            }
            self.lock.lock()
            let active = self.requests[id] != nil
            if active {
                self.requests[id]?.timeoutWork = timeoutWork
            }
            self.lock.unlock()
            if active {
                self.queue.asyncAfter(deadline: .now() + self.timeoutInterval, execute: timeoutWork)
            }
        }
    }

    private func handleConnectionLost(_ lost: NSXPCConnection?) {
        guard let lost else { return }
        let lostId = ObjectIdentifier(lost)
        queue.async { [weak self] in
            guard let self else { return }
            if self.connection === lost {
                self.connection = nil
                lost.invalidate()
            }
            self.failRequests(for: lostId)
        }
    }

    private func failRequests(for connectionId: ObjectIdentifier) {
        lock.lock()
        var failed: [Request] = []
        for (id, request) in requests where request.connectionId == connectionId {
            requests.removeValue(forKey: id)
            bytes -= request.cost
            failed.append(request)
        }
        lock.unlock()
        for request in failed {
            request.timeoutWork?.cancel()
            DispatchQueue.global(qos: .userInitiated).async { request.completion(nil) }
        }
    }

    private func finish(_ id: UUID, html: String?) {
        lock.lock()
        let request = requests.removeValue(forKey: id)
        if let request { bytes -= request.cost }
        lock.unlock()
        guard let request else { return }
        request.timeoutWork?.cancel()
        let valid = html.flatMap { !$0.isEmpty && $0.utf8.count <= Self.maximumBytes ? $0 : nil }
        DispatchQueue.global(qos: .userInitiated).async { request.completion(valid) }
    }
}
