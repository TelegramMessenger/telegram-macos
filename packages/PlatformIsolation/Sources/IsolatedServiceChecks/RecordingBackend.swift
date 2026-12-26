import Foundation
import PlatformServices

public final class RecordingBackend: IsolatedBackend {
    private let backend: IsolatedBackend
    private let lock = NSLock()
    private var frames: [Data] = []
    private var started = 0

    public var launches: Int { lock.withLock { started } }
    public var sent: Int { lock.withLock { frames.count } }

    public init(_ backend: IsolatedBackend) { self.backend = backend }

    public func sent(_ part: Data) -> Int { lock.withLock { frames.filter { $0.range(of: part) != nil }.count } }
    public func sent(_ text: String) -> Int { sent(Data(text.utf8)) }

    public func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        let link = try backend.launch(helper, events: events)
        lock.withLock { started += 1 }
        return Connection(link) { [self] frame in lock.withLock { frames.append(frame) } }
    }

    private final class Connection: IsolatedConnection {
        private let link: IsolatedConnection
        private let record: (Data) -> Void

        init(_ link: IsolatedConnection, record: @escaping (Data) -> Void) { (self.link, self.record) = (link, record) }

        func send(_ frame: Data) {
            record(frame)
            link.send(frame)
        }

        func terminate() { link.terminate() }
    }
}
