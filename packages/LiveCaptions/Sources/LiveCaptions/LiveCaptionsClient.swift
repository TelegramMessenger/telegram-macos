import Foundation

final class LiveCaptionsOnce {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done {
            return false
        }
        done = true
        return true
    }
}

public enum LiveCaptionsClientError: Error, Equatable {
    case serviceMissing
    case loadFailed(String)
}

public final class LiveCaptionStream: CaptionStreamSink {
    public let id: Int64
    private weak var client: LiveCaptionsClient?

    init(id: Int64, client: LiveCaptionsClient) {
        self.id = id
        self.client = client
    }

    public func append(_ samples: [Float]) {
        client?.append(id, samples: samples)
    }

    public func close() {
        client?.close(id)
    }

    deinit {
        client?.close(id)
    }
}

public enum LiveCaptionsOrderedState {
    case ready
    case suspended
    case reconnected
    case failed
}

public final class LiveCaptionsOrderedStream {
    private let id: Int64
    private weak var client: LiveCaptionsClient?

    fileprivate init(id: Int64, client: LiveCaptionsClient) {
        self.id = id
        self.client = client
    }

    public func decode(_ samples: [Float], completion: @escaping ([CaptionEvent]?) -> Void) {
        guard let client else { completion(nil); return }
        client.decodeOrdered(id, samples: samples, completion: completion)
    }

    public func finish(_ completion: @escaping ([CaptionEvent]?) -> Void) {
        guard let client else { completion(nil); return }
        client.finishOrdered(id, completion: completion)
    }

    public func abort() { client?.close(id) }

    deinit { abort() }
}

public final class LiveCaptionsClient: NSObject, LiveCaptionsClientXPC, CaptionStreamProvider {
    private enum ModelSource {
        case paths(URL, URL)
        case files(FileHandle, FileHandle)

        func open() throws -> (FileHandle, FileHandle) {
            switch self {
            case let .paths(recognizer, voiceDetector):
                return try (FileHandle(forReadingFrom: recognizer), FileHandle(forReadingFrom: voiceDetector))
            case let .files(recognizer, voiceDetector):
                return try (Self.duplicate(recognizer), Self.duplicate(voiceDetector))
            }
        }

        private static func duplicate(_ handle: FileHandle) throws -> FileHandle {
            let descriptor = fcntl(handle.fileDescriptor, F_DUPFD_CLOEXEC, 0)
            guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        }
    }

    private final class Model {
        let source: ModelSource
        let threads: Int32

        init(source: ModelSource, threads: Int32) {
            self.source = source
            self.threads = threads
        }
    }

    private struct Open {
        let languages: String
        let handler: ([CaptionEvent]) -> Void
        var orderedState: ((LiveCaptionsOrderedState) -> Void)?
        var orderedReady = false
        var opening: UUID?
        var needsReplay = false
    }

    private let makeConnection: () -> NSXPCConnection
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var connectionLoaded = false
    private var model: Model?
    private var languages: [String] = []
    private var streams: [Int64: Open] = [:]
    private var closing: [Int64: ([CaptionEvent]) -> Void] = [:]
    private var nextStream: Int64 = 1
    private let deliveryQueue: DispatchQueue
    private let orderedOpenTimeout: TimeInterval

    public convenience init(deliveryQueue: DispatchQueue = DispatchQueue(label: "LiveCaptionsClient.delivery", qos: .userInitiated), makeConnection: @escaping () -> NSXPCConnection) {
        self.init(deliveryQueue: deliveryQueue, orderedOpenTimeout: 12, makeConnection: makeConnection)
    }

    init(deliveryQueue: DispatchQueue = DispatchQueue(label: "LiveCaptionsClient.delivery", qos: .userInitiated),
         orderedOpenTimeout: TimeInterval, makeConnection: @escaping () -> NSXPCConnection) {
        self.deliveryQueue = deliveryQueue
        self.orderedOpenTimeout = orderedOpenTimeout
        self.makeConnection = makeConnection
        super.init()
    }

    public static func embedded(bundle: Bundle = .main) -> LiveCaptionsClient? {
        guard let name = LiveCaptionsXPCInterface.embeddedServiceName(bundle: bundle) else {
            return nil
        }
        return LiveCaptionsClient(makeConnection: { NSXPCConnection(serviceName: name) })
    }

    public var availableLanguages: [String] {
        lock.lock()
        defer { lock.unlock() }
        return languages
    }

    public func load(recognizer: URL, voiceDetector: URL, threads: Int, completion: @escaping (Result<[String], LiveCaptionsClientError>) -> Void) {
        load(source: .paths(recognizer, voiceDetector), threads: threads, completion: completion)
    }

    public func load(recognizer: FileHandle, voiceDetector: FileHandle, threads: Int, completion: @escaping (Result<[String], LiveCaptionsClientError>) -> Void) {
        load(source: .files(recognizer, voiceDetector), threads: threads, completion: completion)
    }

    private func load(source: ModelSource, threads: Int, completion: @escaping (Result<[String], LiveCaptionsClientError>) -> Void) {
        let model = Model(source: source, threads: Int32(clamping: threads))
        lock.lock()
        let previous = connection
        self.model = model
        self.connection = nil
        self.connectionLoaded = false
        self.closing.removeAll()
        self.languages = []
        suspendOrderedStreamsLocked()
        let connection = connectLocked()
        for id in streams.keys { scheduleOrderedOpenLocked(id, connection: connection) }
        lock.unlock()
        previous?.invalidate()
        sendLoad(model, connection: connection, completion: completion)
    }

    public func openCaptionStream(languages: [String], handler: @escaping ([CaptionEvent]) -> Void) -> CaptionStreamSink {
        return self.openStream(languages: languages, handler: handler)
    }

    public func openStream(languages: [String], handler: @escaping ([CaptionEvent]) -> Void) -> LiveCaptionStream {
        lock.lock()
        let id = nextStream
        nextStream += 1
        let open = Open(languages: languages.joined(separator: ","), handler: handler)
        streams[id] = open
        let current = connection
        let connection = current ?? connectLocked()
        let reload = current == nil ? model : nil
        let service = connection.remoteObjectProxy as? LiveCaptionsServiceXPC
        lock.unlock()
        if let reload {
            sendLoad(reload, connection: connection, completion: { _ in })
        } else {
            service?.open(id, languages: open.languages, reply: { _ in })
        }
        return LiveCaptionStream(id: id, client: self)
    }

    public func openOrderedStream(languages: [String], state: @escaping (LiveCaptionsOrderedState) -> Void) -> LiveCaptionsOrderedStream {
        lock.lock()
        let id = nextStream
        nextStream += 1
        guard let model else {
            lock.unlock()
            deliveryQueue.async { state(.failed) }
            return LiveCaptionsOrderedStream(id: id, client: self)
        }
        let open = Open(languages: languages.joined(separator: ","), handler: { _ in }, orderedState: state)
        streams[id] = open
        let previous = connection
        let connection = previous ?? connectLocked()
        scheduleOrderedOpenLocked(id, connection: connection)
        if connectionLoaded { openOrderedLocked(id, connection: connection) }
        lock.unlock()
        if previous == nil { sendLoad(model, connection: connection, completion: { _ in }) }
        return LiveCaptionsOrderedStream(id: id, client: self)
    }

    private func scheduleOrderedOpenLocked(_ id: Int64, connection: NSXPCConnection) {
        guard var stream = streams[id], stream.orderedState != nil, stream.opening == nil else { return }
        let token = UUID()
        stream.opening = token
        streams[id] = stream
        deliveryQueue.asyncAfter(deadline: .now() + orderedOpenTimeout) { [weak self, weak connection] in
            guard let connection else { return }
            self?.settleOrderedOpen(id, token: token, connection: connection, opened: false)
        }
    }

    private func openOrderedLocked(_ id: Int64, connection: NSXPCConnection) {
        guard let stream = streams[id], let token = stream.opening else { return }
        let queue = self.deliveryQueue
        let settle: (Bool) -> Void = { [weak self, weak connection] opened in
            queue.async { [weak self, weak connection] in
                guard let connection else { return }
                self?.settleOrderedOpen(id, token: token, connection: connection, opened: opened)
            }
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self, weak connection] error in
            let failure = error as NSError
            if failure.domain == NSCocoaErrorDomain && (failure.code == NSXPCConnectionInterrupted || failure.code == NSXPCConnectionInvalid) {
                queue.async { [weak self, weak connection] in self?.connectionLost(connection) }
            } else {
                settle(false)
            }
        }
        guard let service = proxy as? LiveCaptionsServiceXPC else { settle(false); return }
        service.open(id, languages: stream.languages, reply: settle)
    }

    private func settleOrderedOpen(_ id: Int64, token: UUID, connection: NSXPCConnection, opened: Bool) {
        lock.lock()
        guard self.connection === connection, var stream = streams[id], stream.opening == token,
              let state = stream.orderedState else {
            lock.unlock()
            return
        }
        if opened {
            let readiness: LiveCaptionsOrderedState = stream.needsReplay ? .reconnected : .ready
            stream.orderedReady = true
            stream.opening = nil
            stream.needsReplay = false
            streams[id] = stream
            deliveryQueue.async { state(readiness) }
        } else {
            streams.removeValue(forKey: id)
            deliveryQueue.async { state(.failed) }
        }
        lock.unlock()
        if !opened { (connection.remoteObjectProxy as? LiveCaptionsServiceXPC)?.close(id, reply: {}) }
    }

    fileprivate func decodeOrdered(_ id: Int64, samples: [Float], completion: @escaping ([CaptionEvent]?) -> Void) {
        lock.lock()
        let current = streams[id]?.orderedReady == true ? connection : nil
        lock.unlock()
        guard let current, !samples.isEmpty, samples.count <= LiveCaptionsXPCInterface.maximumAppendSamples else {
            deliveryQueue.async { completion(nil) }
            return
        }
        sendOrdered(on: current, stream: id, completion: completion) { service, reply in
            service.decodeOrdered(id, samples: LiveCaptionsXPCInterface.encode(samples), reply: reply)
        }
    }

    fileprivate func finishOrdered(_ id: Int64, completion: @escaping ([CaptionEvent]?) -> Void) {
        lock.lock()
        let stream = streams.removeValue(forKey: id)
        let current = connection
        lock.unlock()
        guard let current, stream?.orderedReady == true else {
            if stream != nil { (current?.remoteObjectProxy as? LiveCaptionsServiceXPC)?.close(id, reply: {}) }
            deliveryQueue.async { completion(nil) }
            return
        }
        sendOrdered(on: current, stream: nil, completion: completion) { service, reply in
            service.finishOrdered(id, reply: reply)
        }
    }

    private func sendOrdered(on connection: NSXPCConnection, stream: Int64?, completion: @escaping ([CaptionEvent]?) -> Void,
                             request: (LiveCaptionsServiceXPC, @escaping (Data?) -> Void) -> Void) {
        let once = LiveCaptionsOnce()
        let deliveryQueue = self.deliveryQueue
        let send: (Data?) -> Void = { [weak self, weak connection] data in
            guard once.claim() else { return }
            deliveryQueue.async { [weak self, weak connection] in
                guard let self, let connection, let data else { completion(nil); return }
                self.lock.lock()
                let current = self.connection === connection && (stream.map { self.streams[$0]?.orderedReady == true } ?? true)
                self.lock.unlock()
                completion(current ? CaptionEvent.decodeList(data) : nil)
            }
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in send(nil) }
        guard let service = proxy as? LiveCaptionsServiceXPC else { send(nil); return }
        request(service, send)
    }

    public func invalidate() {
        lock.lock()
        let current = connection
        connection = nil
        model = nil
        connectionLoaded = false
        languages = []
        streams.removeAll()
        closing.removeAll()
        lock.unlock()
        current?.invalidate()
    }

    func append(_ id: Int64, samples: [Float]) {
        guard !samples.isEmpty else { return }
        lock.lock()
        let current = streams[id] != nil ? connection : nil
        lock.unlock()
        guard let proxy = current?.remoteObjectProxy as? LiveCaptionsServiceXPC else { return }
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + LiveCaptionsXPCInterface.maximumAppendSamples)
            proxy.append(id, samples: LiveCaptionsXPCInterface.encode(Array(samples[offset ..< end])))
            offset = end
        }
    }

    func close(_ id: Int64) {
        lock.lock()
        let open = streams.removeValue(forKey: id)
        let current = connection
        if let open, current != nil {
            closing[id] = open.handler
        }
        lock.unlock()
        guard open != nil, let current else {
            return
        }
        (current.remoteObjectProxy as? LiveCaptionsServiceXPC)?.close(id, reply: { [weak self] in
            guard let self else {
                return
            }
            self.lock.lock()
            self.closing.removeValue(forKey: id)
            self.lock.unlock()
        })
    }

    public func events(_ stream: Int64, json: Data) {
        lock.lock()
        let handler = streams[stream]?.handler ?? closing[stream]
        lock.unlock()
        guard let handler else {
            return
        }
        let events = CaptionEvent.decodeList(json)
        guard !events.isEmpty else {
            return
        }
        deliveryQueue.async {
            handler(events)
        }
    }

    private func connectLocked() -> NSXPCConnection {
        let created = makeConnection()
        created.remoteObjectInterface = LiveCaptionsXPCInterface.service()
        created.exportedInterface = LiveCaptionsXPCInterface.client()
        created.exportedObject = self
        created.interruptionHandler = { [weak self, weak created] in
            self?.connectionLost(created)
        }
        created.invalidationHandler = { [weak self, weak created] in
            self?.connectionLost(created)
        }
        connection = created
        created.resume()
        return created
    }

    private func suspendOrderedStreamsLocked() {
        for (id, var stream) in streams {
            guard let state = stream.orderedState else { continue }
            if stream.needsReplay {
                streams.removeValue(forKey: id)
                deliveryQueue.async { state(.failed) }
            } else {
                stream.orderedReady = false
                stream.opening = nil
                stream.needsReplay = true
                streams[id] = stream
                deliveryQueue.async { state(.suspended) }
            }
        }
    }

    private func connectionLost(_ lost: NSXPCConnection?) {
        lock.lock()
        guard let lost, connection === lost else {
            lock.unlock()
            return
        }
        connection = nil
        connectionLoaded = false
        closing.removeAll()
        suspendOrderedStreamsLocked()
        let reload = model.flatMap { streams.isEmpty ? nil : ($0, connectLocked()) }
        if let (_, connection) = reload {
            for id in streams.keys { scheduleOrderedOpenLocked(id, connection: connection) }
        }
        lock.unlock()
        lost.invalidate()
        if let (model, connection) = reload {
            sendLoad(model, connection: connection, completion: { _ in })
        }
    }

    private func sendLoad(_ model: Model, connection: NSXPCConnection, completion: @escaping (Result<[String], LiveCaptionsClientError>) -> Void) {
        guard let (recognizer, voiceDetector) = try? model.source.open() else {
            completion(.failure(.loadFailed("the model file can't be opened")))
            return
        }
        let once = LiveCaptionsOnce()
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            if once.claim() {
                completion(.failure(.loadFailed("the service connection was lost: \(error.localizedDescription)")))
            }
        }
        guard let service = proxy as? LiveCaptionsServiceXPC else {
            completion(.failure(.serviceMissing))
            return
        }
        service.load(recognizer, voiceDetector: voiceDetector, threads: model.threads, reply: { [weak self, weak connection] error, languages in
            guard once.claim() else { return }
            guard let self else {
                completion(.failure(.loadFailed("the client is gone")))
                return
            }
            self.lock.lock()
            guard self.model === model, let connection, self.connection === connection else {
                self.lock.unlock()
                completion(.failure(.loadFailed("the model or service changed")))
                return
            }
            if let error {
                for (id, stream) in self.streams {
                    guard let state = stream.orderedState else { continue }
                    self.streams.removeValue(forKey: id)
                    self.deliveryQueue.async { state(.failed) }
                }
                self.lock.unlock()
                completion(.failure(.loadFailed(error)))
                return
            }
            self.languages = languages
            self.connectionLoaded = true
            if let proxy = connection.remoteObjectProxy as? LiveCaptionsServiceXPC {
                for (id, open) in self.streams {
                    if open.orderedState != nil {
                        self.openOrderedLocked(id, connection: connection)
                    } else {
                        proxy.open(id, languages: open.languages, reply: { _ in })
                    }
                }
            }
            self.lock.unlock()
            completion(.success(languages))
        })
    }
}
