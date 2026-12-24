import Foundation
import LiveCaptionsContract
import PlatformServices

public final class LiveCaptionStream: CaptionStreamSink {
    public let id: Int64
    private weak var client: LiveCaptionsClient?

    init(id: Int64, client: LiveCaptionsClient) {
        self.id = id
        self.client = client
    }

    public func append(_ samples: [Float]) { client?.append(id, samples: samples) }
    public func close() { client?.close(id) }

    deinit { close() }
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

public final class LiveCaptionsClient: CaptionStreamProvider {
    private typealias Completion = ([CaptionEvent]?) -> Void

    private enum Step {
        case append([Float], Completion), finish(Completion), close

        var completion: Completion? {
            switch self {
            case let .append(_, completion), let .finish(completion): return completion
            case .close: return nil
            }
        }
    }

    private final class Stream {
        let languages: String
        let handler: (([CaptionEvent]) -> Void)?
        let state: ((LiveCaptionsOrderedState) -> Void)?
        var session: CaptionModelSession?
        var remote: Int64?
        var steps: [Step] = []
        var waitingSamples = 0
        var isOpen = false
        var isBusy = false
        var hasDecoded = false
        var needsReplay = false
        var opening: UUID?

        init(languages: [String], handler: (([CaptionEvent]) -> Void)? = nil, state: ((LiveCaptionsOrderedState) -> Void)? = nil) {
            self.languages = languages.joined(separator: ",")
            self.handler = handler
            self.state = state
        }

        func detach() {
            session = nil
            remote = nil
            isOpen = false
            isBusy = false
            hasDecoded = false
        }

        func takeStep() -> Step {
            let step = steps.removeFirst()
            if case let .append(samples, _) = step { waitingSamples -= samples.count }
            return step
        }
    }

    static let maximumWaitingSamples = 62 * CaptionResampler.outputRate

    private let service: IsolatedService
    private let deliveryQueue: DispatchQueue
    private let orderedOpenTimeout: TimeInterval
    private let lock = NSLock()
    private var model: CaptionModel?
    private var session: CaptionModelSession?
    private var isReady = false
    private var hasLostHelper = false
    private var languages: [String] = []
    private var ledger = CaptionStreamLedger()
    private var streams: [Int64: Stream] = [:]
    private var nextStream: Int64 = 1

    public init(service: IsolatedService, orderedOpenTimeout: TimeInterval = 12,
                deliveryQueue: DispatchQueue = DispatchQueue(label: "LiveCaptionsClient.delivery", qos: .userInitiated)) {
        self.service = service
        self.orderedOpenTimeout = orderedOpenTimeout
        self.deliveryQueue = deliveryQueue
    }

    deinit { session?.release() }

    public static func isEmbedded(in bundle: Bundle = .main) -> Bool {
        #if os(macOS)
        return Bundle(url: bundle.bundleURL.appendingPathComponent("Contents/XPCServices/\(IsolatedHelper.liveCaptions.name).xpc", isDirectory: true))?.bundleIdentifier != nil
        #else
        return hasHelperExecutable(in: helperDirectory(for: bundle))
        #endif
    }

    public static func embedded(bundle: Bundle = .main) -> LiveCaptionsClient? {
        isEmbedded(in: bundle) ? LiveCaptionsClient(service: Platform.current.isolatedService(.liveCaptions)) : nil
    }

    static var helperExecutableName: String {
        #if os(Windows)
        return IsolatedHelper.liveCaptions.name + ".exe"
        #else
        return IsolatedHelper.liveCaptions.name
        #endif
    }

    static func helperDirectory(for bundle: Bundle) -> URL {
        #if os(Linux)
        if bundle === Bundle.main {
            return URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().deletingLastPathComponent()
        }
        #endif
        return bundle.bundleURL
    }

    static func hasHelperExecutable(in directory: URL) -> Bool {
        let candidate = directory.appendingPathComponent(helperExecutableName)
        guard let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true else { return false }
        return FileManager.default.isExecutableFile(atPath: candidate.path)
    }

    public var availableLanguages: [String] { lock.withLock { languages } }

    public func load(recognizer: URL, voiceDetector: URL, threads: Int, completion: @escaping (Result<[String], LiveCaptionsClientError>) -> Void) {
        load(CaptionModel(files: .paths(recognizer, voiceDetector), threads: threads), completion: completion)
    }

    public func load(recognizer: FileHandle, voiceDetector: FileHandle, threads: Int, completion: @escaping (Result<[String], LiveCaptionsClientError>) -> Void) {
        load(CaptionModel(files: .handles(recognizer, voiceDetector), threads: threads), completion: completion)
    }

    private func load(_ model: CaptionModel, completion: @escaping (Result<[String], LiveCaptionsClientError>) -> Void) {
        lock.withLock {
            session?.release()
            suspendStreams()
            start(model, completion: completion)
        }
    }

    public func openCaptionStream(languages: [String], handler: @escaping ([CaptionEvent]) -> Void) -> CaptionStreamSink {
        openStream(languages: languages, handler: handler)
    }

    public func openStream(languages: [String], handler: @escaping ([CaptionEvent]) -> Void) -> LiveCaptionStream {
        LiveCaptionStream(id: lock.withLock { add(Stream(languages: languages, handler: handler)) }, client: self)
    }

    public func openOrderedStream(languages: [String], state: @escaping (LiveCaptionsOrderedState) -> Void) -> LiveCaptionsOrderedStream {
        let id = lock.withLock { () -> Int64 in
            let stream = Stream(languages: languages, state: state)
            guard model == nil else { return add(stream) }
            deliveryQueue.async { state(.failed) }
            nextStream += 1
            return nextStream - 1
        }
        return LiveCaptionsOrderedStream(id: id, client: self)
    }

    public func invalidate() {
        lock.withLock {
            session?.release()
            session = nil
            model = nil
            isReady = false
            languages = []
            for stream in streams.values { abandon(stream) }
            streams = [:]
        }
    }

    func append(_ id: Int64, samples: [Float]) {
        lock.withLock {
            guard model != nil, let stream = streams[id], let handler = stream.handler else { return }
            let completion: Completion = { events in
                if let events, !events.isEmpty { handler(events) }
            }
            let limit = LiveCaptionsXPCInterface.maximumAppendSamples
            for start in stride(from: 0, to: samples.count, by: limit) {
                let part = Array(samples[start ..< min(samples.count, start + limit)])
                stream.steps.append(.append(part, completion))
                stream.waitingSamples += part.count
            }
            while stream.waitingSamples > Self.maximumWaitingSamples { _ = stream.takeStep() }
            pump(stream)
        }
    }

    func close(_ id: Int64) {
        lock.withLock {
            guard let stream = streams.removeValue(forKey: id) else { return }
            if let handler = stream.handler, stream.remote != nil {
                stream.steps.append(.finish { events in
                    if let events, !events.isEmpty { handler(events) }
                })
                pump(stream)
            } else {
                discard(stream)
            }
        }
    }

    fileprivate func decodeOrdered(_ id: Int64, samples: [Float], completion: @escaping ([CaptionEvent]?) -> Void) {
        lock.withLock {
            guard let stream = streams[id], stream.isOpen, !samples.isEmpty, samples.count <= LiveCaptionsXPCInterface.maximumAppendSamples else {
                deliver(nil, to: completion)
                return
            }
            stream.steps.append(.append(samples, completion))
            stream.waitingSamples += samples.count
            pump(stream)
        }
    }

    fileprivate func finishOrdered(_ id: Int64, completion: @escaping ([CaptionEvent]?) -> Void) {
        lock.withLock {
            let stream = streams.removeValue(forKey: id)
            guard let stream, stream.isOpen else {
                if let stream { discard(stream) }
                deliver(nil, to: completion)
                return
            }
            stream.steps.append(.finish(completion))
            pump(stream)
        }
    }

    private func add(_ stream: Stream) -> Int64 {
        let id = nextStream
        nextStream += 1
        streams[id] = stream
        awaitOpening(id, stream)
        if session == nil, let model { start(model) { _ in } }
        pump(stream)
        return id
    }

    private func start(_ model: CaptionModel, completion: @escaping (Result<[String], LiveCaptionsClientError>) -> Void) {
        let session = CaptionModelSession(service: service) { [weak self] in self?.lost($0) }
        self.model = model
        self.session = session
        isReady = false
        hasLostHelper = false
        languages = []
        ledger.reset()
        for (id, stream) in streams { awaitOpening(id, stream) }
        session.load(model) { [weak self] result in
            completion(self?.finishLoading(session, result) ?? .failure(.loadFailed("the client is gone")))
        }
    }

    private func finishLoading(_ session: CaptionModelSession, _ result: Result<[String], LiveCaptionsClientError>) -> Result<[String], LiveCaptionsClientError> {
        lock.withLock {
            guard self.session === session else { return .failure(.loadFailed("the model or service changed")) }
            guard !hasLostHelper, case let .success(languages) = result else {
                session.release()
                self.session = nil
                for (id, stream) in streams { fail(id, stream) }
                if case .success = result { return .failure(.loadFailed("the service connection was lost")) }
                return result
            }
            self.languages = languages
            isReady = true
            for stream in streams.values { pump(stream) }
            return result
        }
    }

    private func lost(_ session: CaptionModelSession) {
        lock.withLock {
            guard self.session === session else { return }
            guard isReady else {
                hasLostHelper = true
                return
            }
            self.session = nil
            isReady = false
            languages = []
            suspendStreams()
            if let model, !streams.isEmpty { start(model) { _ in } }
        }
    }

    private func suspendStreams() {
        for (id, stream) in streams {
            stream.detach()
            guard let state = stream.state else { continue }
            guard !stream.needsReplay else { fail(id, stream); continue }
            abandon(stream)
            stream.opening = nil
            stream.needsReplay = true
            deliveryQueue.async { state(.suspended) }
        }
    }

    private func awaitOpening(_ id: Int64, _ stream: Stream) {
        guard stream.state != nil, stream.opening == nil else { return }
        let token = UUID()
        stream.opening = token
        deliveryQueue.asyncAfter(deadline: .now() + orderedOpenTimeout) { [weak self] in
            self?.lock.withLock {
                if let self, let stream = self.streams[id], stream.opening == token { self.fail(id, stream) }
            }
        }
    }

    private func fail(_ id: Int64, _ stream: Stream) {
        streams[id] = nil
        discard(stream)
        if let state = stream.state { deliveryQueue.async { state(.failed) } }
    }

    private func discard(_ stream: Stream) {
        stream.opening = nil
        abandon(stream)
        guard stream.remote != nil, stream.session === session else { return }
        stream.steps = [.close]
        pump(stream)
    }

    private func abandon(_ stream: Stream) {
        let completions = stream.steps.compactMap(\.completion)
        stream.steps = []
        stream.waitingSamples = 0
        if !completions.isEmpty { deliveryQueue.async { completions.forEach { $0(nil) } } }
    }

    private func pump(_ stream: Stream) {
        guard isReady, let session, !stream.isBusy else { return }
        guard let remote = stream.remote else {
            guard let request = ledger.open(languages: stream.languages), case let .open(id, _) = request else { return closed(stream) }
            stream.session = session
            stream.remote = id
            return send(request, for: stream, on: session, then: { [weak self] in self?.opened(stream, $0 != nil) })
        }
        while !stream.steps.isEmpty {
            let step = stream.takeStep()
            switch step {
            case let .append(samples, completion):
                if let request = ledger.append(remote, samples: samples) {
                    return send(request, for: stream, on: session, completion: completion, then: { [weak self] in self?.decoded(stream, $0 != nil) })
                }
            case let .finish(completion):
                if let request = ledger.finish(remote) {
                    return send(request, for: stream, on: session, completion: completion)
                }
                stream.steps = [.close]
            case .close:
                if let request = ledger.close(remote) { return send(request, for: stream, on: session) }
            }
            if let completion = step.completion { deliver(nil, to: completion) }
        }
    }

    private func send(_ request: CaptionRequest, for stream: Stream, on session: CaptionModelSession, completion: Completion? = nil,
                      then: @escaping Completion = { _ in }) {
        stream.isBusy = true
        session.send(request) { [weak self] reply in
            guard let self else { return }
            self.lock.withLock {
                let isCurrent = self.session === session && stream.session === session
                let events = isCurrent ? self.ledger.receive(reply, answering: request) : nil
                if let completion { self.deliver(events, to: completion) }
                if isCurrent {
                    stream.isBusy = false
                    then(events)
                    self.pump(stream)
                } else if stream.session === session {
                    self.abandon(stream)
                }
            }
        }
    }

    private func opened(_ stream: Stream, _ isOpen: Bool) {
        guard isOpen else { return closed(stream) }
        stream.isOpen = true
        guard let state = stream.state, stream.opening != nil else { return }
        let readiness: LiveCaptionsOrderedState = stream.needsReplay ? .reconnected : .ready
        stream.opening = nil
        stream.needsReplay = false
        deliveryQueue.async { state(readiness) }
    }

    private func closed(_ stream: Stream) {
        if let id = streams.first(where: { $0.value === stream })?.key { fail(id, stream) } else { discard(stream) }
    }

    private func decoded(_ stream: Stream, _ hasSucceeded: Bool) {
        guard !hasSucceeded else { stream.hasDecoded = true; return }
        guard stream.handler != nil, let remote = stream.remote else { return }
        guard stream.hasDecoded else { return closed(stream) }
        if let request = ledger.close(remote) { session?.send(request) { _ in } }
        stream.detach()
    }

    private func deliver(_ events: [CaptionEvent]?, to completion: @escaping Completion) { deliveryQueue.async { completion(events) } }
}
