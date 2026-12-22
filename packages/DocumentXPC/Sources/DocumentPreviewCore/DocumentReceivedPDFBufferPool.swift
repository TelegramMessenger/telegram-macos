import Foundation

public final class DocumentReceivedPDFBufferPool<Buffer> {
    public let buffers: [Buffer]
    private let lock = NSLock()
    private var requests: [Int64?]
    private var acknowledged: [Bool]

    public init(_ buffers: [Buffer]) {
        self.buffers = Array(buffers.prefix(2))
        self.requests = Array(repeating: nil, count: self.buffers.count)
        self.acknowledged = Array(repeating: true, count: self.buffers.count)
    }

    public func take(request: Int64, available: (Buffer) -> Bool) -> (index: Int, buffer: Buffer)? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = buffers.indices.first(where: { acknowledged[$0] && available(buffers[$0]) }) else { return nil }
        requests[index] = request
        acknowledged[index] = false
        return (index, buffers[index])
    }

    public func acknowledge(request: Int64) {
        lock.lock()
        if let index = requests.firstIndex(where: { $0 == request }) { acknowledged[index] = true }
        lock.unlock()
    }

    public func abandon(request: Int64) { acknowledge(request: request) }
}
