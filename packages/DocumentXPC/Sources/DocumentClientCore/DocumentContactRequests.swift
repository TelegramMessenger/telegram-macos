import Foundation
import DocumentRecords

public final class DocumentContactRequests {
    private final class Request {
        let transport = DocumentCancellation()
        var observers: [UInt64: (DocumentCancellation, (DocumentContact?) -> Void)] = [:]
    }

    private let lock = NSLock()
    private let maximumObservers: Int
    private let maximumBytes: Int
    private var requests: [Data: Request] = [:]
    private var nextID: UInt64 = 0
    private var observers = 0
    private var bytes = 0

    public init(maximumObservers: Int = 32, maximumBytes: Int = 1024 * 1024) {
        self.maximumObservers = max(1, maximumObservers)
        self.maximumBytes = max(0, maximumBytes)
    }

    deinit {
        for request in requests.values { request.transport.cancel() }
    }

    public func parse(_ data: Data, start: (@escaping (DocumentContact?) -> Void) -> DocumentCancellation, rejected: (@escaping () -> Void) -> Void, completion: @escaping (DocumentContact?) -> Void) -> DocumentCancellation {
        let cancellation = DocumentCancellation()
        lock.lock()
        let existing = requests[data]
        guard observers < maximumObservers, existing != nil || data.count <= maximumBytes - bytes else {
            lock.unlock()
            rejected { if !cancellation.isCancelled { completion(nil) } }
            return cancellation
        }
        let request = existing ?? Request()
        if existing == nil {
            requests[data] = request
            bytes += data.count
        }
        let id = nextID
        nextID &+= 1
        request.observers[id] = (cancellation, completion)
        observers += 1
        lock.unlock()
        cancellation.install { [weak self, weak request] in
            guard let self, let request else { return }
            self.lock.lock()
            if request.observers.removeValue(forKey: id) != nil { self.observers -= 1 }
            let abandoned = request.observers.isEmpty && self.requests[data] === request
            if abandoned {
                self.requests.removeValue(forKey: data)
                self.bytes -= data.count
            }
            self.lock.unlock()
            if abandoned { request.transport.cancel() }
        }
        if existing == nil {
            let transport = start { [weak self, weak request] value in
                guard let self, let request else { return }
                self.lock.lock()
                guard self.requests[data] === request else { self.lock.unlock(); return }
                self.requests.removeValue(forKey: data)
                self.bytes -= data.count
                let callbacks = Array(request.observers.values)
                self.observers -= callbacks.count
                request.observers.removeAll()
                self.lock.unlock()
                for (token, callback) in callbacks {
                    token.install {}
                    if !token.isCancelled { callback(value) }
                }
            }
            request.transport.install { transport.cancel() }
        }
        return cancellation
    }
}
