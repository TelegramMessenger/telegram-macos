import Foundation
import AppKit
import IOSurface
import CommonCrypto

public final class DocumentCancellation {
    public init() {}
    private let lock = NSLock()
    private var cancelled = false
    private var action: (() -> Void)?

    public func cancel() {
        lock.lock()
        cancelled = true
        let action = self.action
        self.action = nil
        lock.unlock()
        action?()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func install(_ action: @escaping () -> Void) {
        lock.lock()
        let cancelled = self.cancelled
        if !cancelled { self.action = action }
        lock.unlock()
        if cancelled { action() }
    }
}

final class DocumentProgressReceiver: NSObject, DocumentProgressXPC {
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let receive: (Int64, Double) -> Void
    private var latest: (Int64, Double)?
    private var pending = false

    init(queue: DispatchQueue, _ receive: @escaping (Int64, Double) -> Void) {
        self.queue = queue
        self.receive = receive
    }

    func progress(_ request: Int64, fraction: Double) {
        guard fraction.isFinite, fraction >= 0, fraction <= 1 else { return }
        lock.lock()
        latest = (request, fraction)
        let enqueue = !pending
        pending = true
        lock.unlock()
        guard enqueue else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let value = self.latest
            self.latest = nil
            self.pending = false
            self.lock.unlock()
            if let value { self.receive(value.0, value.1) }
        }
    }
}

final class DocumentLossBudget {
    static let process = DocumentLossBudget()
    static let maximumWarmupFailures = 6

    private let lock = NSLock()
    private var warmupFailures = 0
    private var sandboxRefused = false

    var allowsWarmth: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !sandboxRefused && warmupFailures < Self.maximumWarmupFailures
    }

    var failureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return warmupFailures
    }

    func recordWarmupFailure() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        warmupFailures += 1
        return warmupFailures == Self.maximumWarmupFailures
    }

    func recordSandboxRefusal() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let first = !sandboxRefused
        sandboxRefused = true
        return first
    }
}

public final class DocumentClient {
    public enum Stage: String {
        case connectionStarted, sandboxConfirmed, requestSent, replyDequeued, replyDecoded, completionDelivered
    }

    private static let logLock = NSLock()
    private static var logSink: ((String) -> Void)?
    public static var log: ((String) -> Void)? {
        get {
            logLock.lock()
            defer { logLock.unlock() }
            return logSink
        }
        set {
            logLock.lock()
            logSink = newValue
            logLock.unlock()
        }
    }

    public static let idleTimeout: TimeInterval = 90

    public static let shared: DocumentClient = {
        let client = DocumentClient(poisonFile: DocumentFailurePolicy.defaultFile, lossBudget: .process, recognitionConnection: {
            bundledConnection("DocumentRecognitionService.xpc")
        }) {
            bundledConnection(DocumentLimits.bundleName)
        }
        client.name = "pdf"
        client.recognitionClient?.name = "recognition"
        client.subjectClient?.name = "subject"
        client.subjectClient?.idleTimeout = idleTimeout
        client.lazyRecognition = true
        client.lazyPDFBuffers = true
        client.idleTimeout = idleTimeout
        client.recognitionClient?.idleTimeout = idleTimeout
        DocumentMemoryPressure.install()
        return client
    }()

    public static let fast: DocumentClient = {
        let client = DocumentClient(poisonFile: DocumentFailurePolicy.defaultFile, lossBudget: .process) {
            bundledConnection("DocumentFastService.xpc")
        }
        client.name = "fast"
        client.prewarmsRecognition = false
        client.prewarmsPDFBuffers = false
        client.warmupParts = [.text, .contact]
        client.idleTimeout = idleTimeout
        DocumentMemoryPressure.install()
        return client
    }()

    private static func bundledConnection(_ bundleName: String) -> NSXPCConnection? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(bundleName)")
        guard let name = Bundle(url: url)?.bundleIdentifier else { return nil }
        return NSXPCConnection(serviceName: name)
    }

    private enum Operation {
        case receivedPDF(Data)
        case pdf(Data, Int, Int, Int, Bool)
        case pdfNatural(Data, Int, Bool)
        case text(Data, DocumentTextFormat, DocumentMarkdownLockdown? = nil)
        case vision(CGImage, DocumentRecognitionMode)
        case subject(CGImage, CGPoint?, CGColorSpace, Data)
        case native(Data, Int32, CGImage?)
    }

    private final class Request {
        let id: Int64
        let operation: Operation
        let cost: Int
        let cancellation: DocumentCancellation
        let completion: (Data?, IOSurface?, NSData?) -> (Bool, () -> Void)
        let progress: ((Double) -> Void)?
        var progressReceiver: DocumentProgressReceiver?
        var digest = Data()
        var culpritDigest = Data()
        var surface: IOSurface?
        var pixelSnapshot: DocumentMappedData?
        var prepared = false
        var pixelDigestContext: CGContext?

        init(id: Int64, operation: Operation, cost: Int, cancellation: DocumentCancellation, progress: ((Double) -> Void)?, completion: @escaping (Data?, IOSurface?, NSData?) -> (Bool, () -> Void)) {
            self.id = id
            self.operation = operation
            self.cost = cost
            self.cancellation = cancellation
            self.progress = progress
            self.completion = completion
        }
    }

    private enum State { case stopped, starting, ready }
    private final class Admission {
        let lock = NSLock()
        var count = 0
        var bytes = 0
        var waiting: [(id: UUID, cost: Int, enqueue: () -> Void)] = []
        var waitingBytes = 0

        func release(_ cost: Int) {
            lock.lock()
            count -= 1
            bytes -= cost
            var ready: [() -> Void] = []
            while let next = waiting.first, count < DocumentLimits.maximumQueued, next.cost <= DocumentLimits.maximumPendingBytes - bytes {
                waiting.removeFirst()
                waitingBytes -= next.cost
                count += 1
                bytes += next.cost
                ready.append(next.enqueue)
            }
            lock.unlock()
            for enqueue in ready { enqueue() }
        }
    }
    private let queue = DispatchQueue(label: "org.telegram.Document.client", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let callbacks = DispatchQueue(label: "org.telegram.Document.callbacks", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let makeConnection: () -> NSXPCConnection?
    private let recognitionClient: DocumentClient?
    private let subjectClient: DocumentClient?
    var prewarmsPDFBuffers: Bool
    public var prewarmsRecognition = true
    var warmupParts: DocumentWarmupParts?
    private var preparedParts: DocumentWarmupParts {
        if let warmupParts { return warmupParts }
        if recognitionClient != nil { return [.pdf] }
        return prewarmsRecognition ? [.pdf, .text, .vision] : [.pdf, .text]
    }
    private let diagnostic: ((String) -> Void)?
    private let trace: ((Stage, Int64?) -> Void)?
    private let admissionState: Admission
    private var admission: NSLock { admissionState.lock }
    private var admittedCount: Int {
        get { admissionState.count }
        set { admissionState.count = newValue }
    }
    private var admittedBytes: Int {
        get { admissionState.bytes }
        set { admissionState.bytes = newValue }
    }
    let phoneFormattingCache = DocumentPhoneFormattingCache()
    let contactCache = DocumentContactCache()
    let contactRequests = DocumentContactRequests()
    let contactPrefetcher = DocumentContactPrefetcher()
    private var failurePolicy: DocumentFailurePolicy
    private var suspectStrikes = Set<Data>()
    static let maximumSuspectStrikes = 64
    private let poisonFile: URL?
    private var failurePolicyLoaded = false
    private var state = State.stopped
    private var connection: NSXPCConnection?
    private var remoteProxy: DocumentServiceXPC?
    private var board: IOSurface?
    private var reusableSurface: IOSurface?
    private var reusableSurfaceRelease: DispatchWorkItem?
    private var generation: UInt64 = 0
    private var nextID: Int64 = 1
    private var requests: [Request] = []
    private var active: Request?
    private var awaitingNaturalDelivery: Int64?
    private var timeout: DispatchWorkItem?
    private var reconnect: DispatchWorkItem?
    private var nextConnectionTime: TimeInterval = 0
    private var wantsPrewarm = false
    private var warming = false
    private var warmed = false
    private var receivedPDFBuffers: [IOSurface] = []
    private var warmCompletions: [(Bool) -> Void] = []
    private var warmLeases = 0
    private var parserWarmLeases = 0
    private var warmthHeld = false
    private var keepalive: DispatchSourceTimer?
    var keepaliveInterval: TimeInterval = 15
    var warmRetryInterval: TimeInterval = 1
    var maximumWarmRetryInterval: TimeInterval = 60
    var name = "document"
    var lifecycleLog: ((String) -> Void)?
    let lossBudget: DocumentLossBudget
    private var warmLosses = 0
    private var nextWarmConnectionTime: TimeInterval = 0
    private var reconnectAt: TimeInterval = 0
    var idleTimeout: TimeInterval?
    private var idleClose: DispatchWorkItem?
    var lazyRecognition = false
    var preemptsWarmup = false
    var lazyPDFBuffers = false
    private var preparingPDFBuffers = false
    private var pdfBuffersRequested = false
    #if DEBUG
    var requiresBoard = true { didSet { recognitionClient?.requiresBoard = requiresBoard; subjectClient?.requiresBoard = requiresBoard } }
    var testCulpritMarker: (() -> Bool)? { didSet { recognitionClient?.testCulpritMarker = testCulpritMarker; subjectClient?.testCulpritMarker = testCulpritMarker } }
    var testDidHashBytes: ((Int) -> Void)?
    var testMakePixelDigestContext: ((CGImage) -> CGContext?)?
    var testRecognizeWithoutSurface: ((DocumentRecognitionMode, @escaping (Data?) -> Void) -> Void)? { didSet { recognitionClient?.testRecognizeWithoutSurface = testRecognizeWithoutSurface } }
    #else
    private let requiresBoard = true
    #endif
    var startupTimeout: TimeInterval = 5 { didSet { recognitionClient?.startupTimeout = startupTimeout; subjectClient?.startupTimeout = startupTimeout } }
    var warmupTimeout: TimeInterval = DocumentLimits.watchdog + 2 { didSet { recognitionClient?.warmupTimeout = warmupTimeout; subjectClient?.warmupTimeout = warmupTimeout } }
    var responseTimeout: TimeInterval = DocumentLimits.watchdog + 2 { didSet { recognitionClient?.responseTimeout = responseTimeout; subjectClient?.responseTimeout = responseTimeout } }
    var backoff: TimeInterval = 0.25 { didSet { recognitionClient?.backoff = backoff; subjectClient?.backoff = backoff } }

    public convenience init(poisonFile: URL? = nil, diagnostic: ((String) -> Void)? = nil, trace: ((Stage, Int64?) -> Void)? = nil, recognitionConnection: (() -> NSXPCConnection?)? = nil, makeConnection: @escaping () -> NSXPCConnection?) {
        self.init(poisonFile: poisonFile, diagnostic: diagnostic, trace: trace, lossBudget: DocumentLossBudget(), recognitionConnection: recognitionConnection, admission: Admission(), prewarmsPDFBuffers: true, makeConnection: makeConnection)
    }

    convenience init(poisonFile: URL? = nil, lossBudget: DocumentLossBudget, recognitionConnection: (() -> NSXPCConnection?)? = nil, makeConnection: @escaping () -> NSXPCConnection?) {
        self.init(poisonFile: poisonFile, diagnostic: nil, trace: nil, lossBudget: lossBudget, recognitionConnection: recognitionConnection, admission: Admission(), prewarmsPDFBuffers: true, makeConnection: makeConnection)
    }

    private init(poisonFile: URL?, diagnostic: ((String) -> Void)?, trace: ((Stage, Int64?) -> Void)?, lossBudget: DocumentLossBudget, recognitionConnection: (() -> NSXPCConnection?)?, admission: Admission, prewarmsPDFBuffers: Bool, makeConnection: @escaping () -> NSXPCConnection?) {
        self.makeConnection = makeConnection
        self.admissionState = admission
        self.prewarmsPDFBuffers = prewarmsPDFBuffers
        self.lossBudget = lossBudget
        self.recognitionClient = recognitionConnection.map { DocumentClient(poisonFile: poisonFile, diagnostic: diagnostic, trace: trace, lossBudget: lossBudget, recognitionConnection: nil, admission: admission, prewarmsPDFBuffers: false, makeConnection: $0) }
        self.subjectClient = recognitionConnection.map { DocumentClient(poisonFile: poisonFile, diagnostic: diagnostic, trace: trace, lossBudget: DocumentLossBudget(), recognitionConnection: nil, admission: admission, prewarmsPDFBuffers: false, makeConnection: $0) }
        self.diagnostic = diagnostic
        self.trace = trace
        self.poisonFile = poisonFile
        self.failurePolicy = DocumentFailurePolicy()
        self.recognitionClient?.warmupParts = [.vision]
        self.subjectClient?.warmupParts = [.subject]
        self.subjectClient?.preemptsWarmup = true
    }

    deinit {
        timeout?.cancel()
        keepalive?.cancel()
        reconnect?.cancel()
        idleClose?.cancel()
        reusableSurfaceRelease?.cancel()
        connection?.invalidate()
        let warmCompletions = self.warmCompletions
        callbacks.async { warmCompletions.forEach { $0(false) } }
        for request in requests {
            callbacks.async {
                if !request.cancellation.isCancelled { request.completion(nil, nil, nil).1() }
            }
        }
    }

    public func prewarmRecognition(completion: ((Bool) -> Void)? = nil) {
        if let recognitionClient {
            recognitionClient.prewarmLocal(completion: completion)
        } else if prewarmsRecognition {
            prewarmLocal(completion: completion)
        } else {
            callbacks.async { completion?(false) }
        }
    }

    public func prewarmSubjectLifting(completion: ((Bool) -> Void)? = nil) {
        if let subjectClient {
            subjectClient.prewarmLocal(completion: completion)
        } else if warmupParts == [.subject] {
            prewarmLocal(completion: completion)
        } else {
            callbacks.async { completion?(false) }
        }
    }

    public func prewarm(completion: ((Bool) -> Void)? = nil) {
        if let recognitionClient, !lazyRecognition {
            let group = DispatchGroup()
            let lock = NSLock()
            var success = true
            for client in [self, recognitionClient] {
                group.enter()
                client.prewarmLocal { ready in
                    lock.lock()
                    success = success && ready
                    lock.unlock()
                    group.leave()
                }
            }
            group.notify(queue: callbacks) { completion?(success) }
        } else {
            prewarmLocal(completion: completion)
        }
    }

    private func prewarmLocal(completion: ((Bool) -> Void)?) {
        queue.async { [weak self] in
            guard let self else { completion?(false); return }
            if self.warmed {
                self.callbacks.async { completion?(true) }
                return
            }
            guard self.lossBudget.allowsWarmth else {
                self.callbacks.async { completion?(false) }
                return
            }
            if let completion {
                guard self.warmCompletions.count < DocumentLimits.maximumQueued else {
                    self.callbacks.async { completion(false) }
                    return
                }
                self.warmCompletions.append(completion)
            }
            self.wantsPrewarm = true
            self.connect()
            self.pump()
        }
    }

    public func keepWarm(prewarm: Bool = true) -> DocumentCancellation {
        let cancellation = DocumentCancellation()
        let recognitionLease = lazyRecognition ? nil : recognitionClient?.keepWarm(prewarm: prewarm)
        cancellation.install { recognitionLease?.cancel() }
        queue.async { [weak self] in
            guard let self, !cancellation.isCancelled else { return }
            self.warmLeases += 1
            if prewarm { self.parserWarmLeases += 1 }
            self.cancelIdleClose()
            self.holdWarmthIfNeeded()
            if self.keepalive == nil {
                let timer = DispatchSource.makeTimerSource(queue: self.queue)
                timer.schedule(deadline: .now() + self.keepaliveInterval, repeating: self.keepaliveInterval, leeway: .seconds(1))
                timer.setEventHandler { [weak self] in
                    guard let self, self.warmLeases > 0 else { return }
                    if self.state == .ready {
                        if self.warmed || self.parserWarmLeases == 0 || !self.lossBudget.allowsWarmth {
                            self.proxy()?.ping { _ in }
                        } else {
                            self.wantsPrewarm = true
                            self.pump()
                        }
                    } else if self.lossBudget.allowsWarmth {
                        self.connect()
                    }
                }
                self.keepalive = timer
                timer.resume()
            }
            if self.lossBudget.allowsWarmth {
                self.wantsPrewarm = self.wantsPrewarm || (prewarm && !self.warmed)
                self.connect()
                self.pump()
            }
            cancellation.install { [weak self] in
                recognitionLease?.cancel()
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.warmLeases -= 1
                    if prewarm { self.parserWarmLeases -= 1 }
                    if self.warmLeases == 0 {
                        if self.warmthHeld { self.proxy()?.releaseWarmth?() }
                        self.warmthHeld = false
                        self.keepalive?.cancel()
                        self.keepalive = nil
                        if self.requests.isEmpty && self.warmCompletions.isEmpty {
                            self.reconnect?.cancel()
                            self.reconnect = nil
                        }
                        self.scheduleIdleClose()
                    }
                }
            }
        }
        return cancellation
    }

    private func holdWarmthIfNeeded() {
        guard state == .ready, warmLeases > 0, !warmthHeld, let retain = proxy()?.retainWarmth else { return }
        warmthHeld = true
        retain({})
    }

    private func finishPrewarm(_ success: Bool) {
        warming = false
        warmed = success
        wantsPrewarm = false
        if success { warmLosses = 0 }
        let completions = warmCompletions
        warmCompletions.removeAll()
        callbacks.async { completions.forEach { $0(success) } }
    }

    private func startPrewarm() {
        guard !warming, let proxy = proxy() else { return }
        let parts = preparedParts
        let prewarm: (@escaping (Bool) -> Void) -> Void
        if let prepare = proxy.prewarmParts {
            prewarm = { prepare(parts.rawValue, $0) }
        } else if let prepare = proxy.prewarm {
            prewarm = { prepare(parts.contains(.vision), $0) }
        } else {
            finishPrewarm(false)
            return
        }
        warming = true
        let generation = self.generation
        setTimeout(warmupTimeout, generation: generation)
        prewarm { [weak self] success in
            self?.queue.async { [weak self] in
                guard let self, self.generation == generation, self.warming else { return }
                if !success {
                    self.note("warmup failed generation=\(generation)")
                    self.recordWarmupFailure()
                }
                if success, self.prewarmsPDFBuffers, !self.lazyPDFBuffers, let prepare = self.proxy()?.prepareReceivedPDFBuffers {
                    self.pdfBuffersRequested = true
                    prepare { [weak self] buffers in
                        self?.queue.async { [weak self] in
                            guard let self, self.generation == generation, self.warming else { return }
                            if let buffers, buffers.count == 2, buffers.allSatisfy(DocumentReceivedPDFWire.validBuffer), IOSurfaceGetID(buffers[0]) != IOSurfaceGetID(buffers[1]) {
                                for buffer in buffers { _ = buffer.baseAddress }
                                self.receivedPDFBuffers = buffers
                            }
                            self.completePrewarm(success)
                        }
                    }
                } else {
                    self.completePrewarm(success)
                }
            }
        }
        DocumentReceivedPDFWire.prewarmDisplayProfile()
    }

    private func completePrewarm(_ success: Bool) {
        if active == nil {
            timeout?.cancel()
            timeout = nil
        }
        finishPrewarm(success)
        pump()
    }

    @discardableResult
    public func renderPDF(data: Data, page: Int = 0, size: CGSize, includeText: Bool = true, completion: @escaping (DocumentPDFPage?) -> Void) -> DocumentCancellation {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, page >= 0, page <= Int(Int32.max), size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1, size.width <= 8192, size.height <= 8192 else { return reject { completion(nil) } }
        let width = Int(size.width.rounded(.up)), height = Int(size.height.rounded(.up))
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)) else { return reject { completion(nil) } }
        return submit(.pdf(data, page, width, height, includeText), cost: data.count + width * height * 4) { reply, surface, _ in
            guard let metadata = DocumentWire.decode(DocumentPDFMetadata.self, data: reply), metadata.isValid, page < metadata.pageCount, let surface, metadata.renderedSize.width <= CGFloat(surface.width), metadata.renderedSize.height <= CGFloat(surface.height), let fullImage = DocumentLimits.image(surface), let image = fullImage.cropping(to: CGRect(origin: .zero, size: metadata.renderedSize)) else { return (reply == nil, { completion(nil) }) }
            return (true, { completion(DocumentPDFPage(imageSize: metadata.imageSize, image: image, text: metadata.text, pageCount: metadata.pageCount, pageSize: metadata.pageSize)) })
        }
    }

    @discardableResult
    public func renderReceivedPDFPreview(data: Data, completion: @escaping (DocumentPDFPage?) -> Void) -> DocumentCancellation {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, DocumentReceivedMedia.requiresPDFService(data, isLocal: false) else { return reject { completion(nil) } }
        return submit(.receivedPDF(data), cost: data.count) { reply, surface, pixels in
            guard let reply else { return (pixels == nil && surface == nil, { completion(nil) }) }
            if let surface {
                let page = DocumentReceivedPDFWire.decode(metadata: reply, surface: surface)
                return (page != nil || DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: reply, surface: surface), { completion(page) })
            }
            if let pixels {
                let page = DocumentReceivedPDFWire.decode(metadata: reply, pixels: pixels)
                return (page != nil || DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: reply, pixels: pixels), { completion(page) })
            }
            let page = DocumentNaturalWire.decode(reply)
            return (page != nil || DocumentReceivedPDFWire.hasDisplayProfileMismatch(reply), { completion(page) })
        }
    }

    @discardableResult
    public func renderPDFNatural(data: Data, page: Int = 0, includeText: Bool = true, completion: @escaping (DocumentPDFPage?) -> Void) -> DocumentCancellation {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, page >= 0, page <= Int(Int32.max) else { return reject { completion(nil) } }
        return submit(.pdfNatural(data, page, includeText), cost: data.count) { [diagnostic] reply, surface, _ in
            if let reply, let stage = DocumentNaturalWire.diagnostic(reply) {
                diagnostic?("Document natural import rejected at: " + stage)
                return (false, { completion(nil) })
            }
            if surface == nil, let reply, let result = DocumentNaturalWire.decode(reply), page < result.pageCount {
                return (true, { completion(result) })
            }
            guard let metadata = DocumentWire.decode(DocumentPDFMetadata.self, data: reply), metadata.isValid, page < metadata.pageCount, let surface, metadata.renderedSize.width == CGFloat(surface.width), metadata.renderedSize.height == CGFloat(surface.height), let image = DocumentLimits.image(surface, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return (reply == nil, { completion(nil) }) }
            return (true, { completion(DocumentPDFPage(imageSize: metadata.imageSize, image: image, text: metadata.text, pageCount: metadata.pageCount, pageSize: metadata.pageSize)) })
        }
    }

    @discardableResult
    public func importSanitizedText(data: Data, format: DocumentTextFormat, completion: @escaping (DocumentAttributedText?) -> Void) -> DocumentCancellation {
        let strictFormat: DocumentTextFormat
        switch format.sourceFormat {
        case .rtf: strictFormat = .sanitizedRTF
        case .rtfd: strictFormat = .sanitizedRTFD
        case .html: strictFormat = .sanitizedHTML
        default: return reject { completion(nil) }
        }
        guard !data.isEmpty, data.count <= DocumentTextPolicy.maximumInputBytes else { return reject { completion(nil) } }
        return submit(.text(data, strictFormat), cost: data.count) { reply, _, _ in
            guard let value = DocumentWire.decode(DocumentAttributedText.self, data: reply), value.isSanitized else { return (reply == nil, { completion(nil) }) }
            return (true, { completion(value) })
        }
    }

    @discardableResult
    public func importText(data: Data, format: DocumentTextFormat, completion: @escaping (DocumentAttributedText?) -> Void) -> DocumentCancellation {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumRichTextBytes else { return reject { completion(nil) } }
        if format.isSanitized { return importSanitizedText(data: data, format: format, completion: completion) }
        return submit(.text(data, format), cost: data.count) { reply, _, _ in
            guard let value = DocumentWire.decode(DocumentAttributedText.self, data: reply), value.isValid else { return (reply == nil, { completion(nil) }) }
            return (true, { completion(value) })
        }
    }

    @discardableResult
    public func importInlineMarkdown(data: Data, arriving: Bool = false, display: Bool = true, lockdown: DocumentMarkdownLockdown? = nil, completion: @escaping (DocumentInlineMarkdown?) -> Void) -> DocumentCancellation {
        guard !data.isEmpty, data.count <= DocumentTextPolicy.maximumInputBytes else { return reject { completion(nil) } }
        guard lockdown?.isValid != false else { return reject { completion(nil) } }
        return submit(.text(data, display ? (arriving ? .streamingMarkdown : .inlineMarkdown) : .outgoingMarkdown, lockdown), cost: data.count, waitForAdmission: true) { reply, _, _ in
            guard let value = DocumentWire.decode(DocumentInlineMarkdown.self, data: reply), value.isValid else { return (reply == nil, { completion(nil) }) }
            return (true, { completion(value) })
        }
    }

    @available(macOS 12.0, *)
    @discardableResult
    public func importPreparedMarkdown(data: Data, completion: @escaping (DocumentPreparedMarkdown?) -> Void) -> DocumentCancellation {
        guard !data.isEmpty, data.count <= DocumentTextPolicy.maximumInputBytes else { return reject { completion(nil) } }
        return submit(.text(data, .preparedMarkdown), cost: data.count) { reply, _, _ in
            guard let value = DocumentWire.decode(DocumentPreparedMarkdown.self, data: reply), value.isValid else { return (reply == nil, { completion(nil) }) }
            return (true, { completion(value) })
        }
    }

    @available(macOS 12.0, *)
    @discardableResult
    public func importMarkdown(data: Data, sanitized: Bool = false, completion: @escaping (DocumentMarkdownText?) -> Void) -> DocumentCancellation {
        guard !data.isEmpty, data.count <= 2_097_152 else { return reject { completion(nil) } }
        return submit(.text(data, sanitized ? .sanitizedMarkdown : .markdown), cost: data.count) { reply, _, _ in
            guard let value = DocumentWire.decode(DocumentMarkdownText.self, data: reply), value.isValid, !sanitized || value.isSanitized else { return (reply == nil, { completion(nil) }) }
            return (true, { completion(value) })
        }
    }

    @discardableResult
    public func recognize(image: CGImage, mode: DocumentRecognitionMode, progress: ((Double) -> Void)? = nil, completion: @escaping ([DocumentRecognition]?) -> Void) -> DocumentCancellation {
        if let recognitionClient { return recognitionClient.recognize(image: image, mode: mode, progress: progress, completion: completion) }
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, image.width * 4)) else { return reject { completion(nil) } }
        return submit(.vision(image, mode), cost: image.width * image.height * 4 + Self.pixelDigestScratchBytes(image), progress: progress) { reply, _, _ in
            guard let values = DocumentWire.decode([DocumentRecognition].self, data: reply), values.count <= DocumentLimits.maximumObservations, values.allSatisfy(\.isValid), values.reduce(0, { $0 + $1.text.utf16.count }) <= DocumentLimits.maximumTextUnits else { return (reply == nil, { completion(nil) }) }
            return (true, { completion(values) })
        }
    }

    @discardableResult
    public func liftSubject(image: CGImage, point: CGPoint?, completion: @escaping (DocumentLiftedSubject?) -> Void) -> DocumentCancellation {
        if let subjectClient { return subjectClient.liftSubject(image: image, point: point, completion: completion) }
        if let recognitionClient { return recognitionClient.liftSubject(image: image, point: point, completion: completion) }
        guard DocumentSubjectWire.validInput(width: image.width, height: image.height), let transport = DocumentSubjectWire.transport(image.colorSpace) else { return reject { completion(nil) } }
        return submit(.subject(image, point, transport.space, transport.data), cost: image.width * image.height * 4) { reply, surface, _ in
            guard let reply, !reply.isEmpty else { return (true, { completion(nil) }) }
            guard let metadata = DocumentWire.decode(DocumentSubject.self, data: reply), let surface, let result = DocumentSubjectWire.image(metadata: metadata, surface: surface) else { return (false, { completion(nil) }) }
            return (true, { completion(DocumentLiftedSubject(image: result, rect: metadata.rect)) })
        }
    }

    @discardableResult
    public func parseNative(data: Data, kind: Int32, image: CGImage? = nil, validate: @escaping (Data) -> Bool, completion: @escaping (Data?) -> Void) -> DocumentCancellation {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, DocumentNativeKind(rawValue: kind) != nil else { return reject { completion(nil) } }
        guard kind != DocumentNativeKind.contact.rawValue || (image == nil && data.count <= DocumentLimits.maximumContactBytes) else { return reject { completion(nil) } }
        var cost = data.count
        if let image {
            guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, image.width * 4)) else { return reject { completion(nil) } }
            cost += image.width * image.height * 4 + Self.pixelDigestScratchBytes(image)
        }
        guard kind != 2 || image != nil else { return reject { completion(nil) } }
        let maximumReplyBytes = kind == DocumentNativeKind.contact.rawValue ? DocumentContactLimits.maximumReplyBytes : [DocumentNativeKind.receivedPDFPreview.rawValue, DocumentNativeKind.boundedImage.rawValue].contains(kind) ? DocumentNaturalWire.maximumReplyBytes : DocumentLimits.maximumReplyBytes
        return submit(.native(data, kind, image), cost: cost) { reply, _, _ in
            guard let reply else { return (true, { completion(nil) }) }
            guard reply.count <= maximumReplyBytes, validate(reply) else { return (false, { completion(nil) }) }
            return (true, { completion(reply) })
        }
    }

    private func reject(_ completion: @escaping () -> Void) -> DocumentCancellation {
        let cancellation = DocumentCancellation()
        callbacks.async { if !cancellation.isCancelled { completion() } }
        return cancellation
    }

    func deliverContact(_ value: DocumentContact, completion: @escaping (DocumentContact?) -> Void) -> DocumentCancellation {
        reject { completion(value) }
    }

    func rejectContact(_ completion: @escaping () -> Void) {
        callbacks.async(execute: completion)
    }

    private func submit(_ operation: Operation, cost: Int, progress: ((Double) -> Void)? = nil, waitForAdmission: Bool = false, completion: @escaping (Data?, IOSurface?, NSData?) -> (Bool, () -> Void)) -> DocumentCancellation {
        let cancellation = DocumentCancellation()
        let enqueue = { [weak self, weak admissionState] in
            guard let self else { admissionState?.release(cost); return }
            self.queue.async { [weak self, admissionState = self.admissionState] in
                guard let self else { admissionState.release(cost); return }
                let request = Request(id: self.nextID, operation: operation, cost: cost, cancellation: cancellation, progress: progress, completion: completion)
                self.nextID &+= 1
                self.requests.append(request)
                cancellation.install { [weak self, weak request] in
                    self?.queue.async { [weak self, weak request] in
                        guard let self, let request else { return }
                        if self.active === request { self.proxy()?.cancel(request.id) } else { self.finish(request, reply: nil) }
                    }
                }
                if cancellation.isCancelled { self.finish(request, reply: nil) }
                else if self.state == .ready { self.pump() }
                else {
                    self.connect()
                    self.prepareRecognitionWhileStarting()
                }
            }
        }
        admission.lock()
        let accepted = admittedCount < DocumentLimits.maximumQueued && cost <= DocumentLimits.maximumPendingBytes - admittedBytes
        if accepted {
            admittedCount += 1
            admittedBytes += cost
            admission.unlock()
            enqueue()
        } else if waitForAdmission, admissionState.waiting.count < 256, cost <= 16 * 1024 * 1024 - admissionState.waitingBytes {
            let id = UUID()
            admissionState.waiting.append((id, cost, enqueue))
            admissionState.waitingBytes += cost
            cancellation.install { [weak admissionState] in
                guard let admissionState else { return }
                admissionState.lock.lock()
                if let index = admissionState.waiting.firstIndex(where: { $0.id == id }) {
                    admissionState.waitingBytes -= admissionState.waiting.remove(at: index).cost
                }
                admissionState.lock.unlock()
            }
            admission.unlock()
        } else {
            admission.unlock()
            callbacks.async { if !cancellation.isCancelled { completion(nil, nil, nil).1() } }
        }
        return cancellation
    }

    private func connect() {
        guard state == .stopped else { return }
        let demanded = !requests.isEmpty || !warmCompletions.isEmpty
        guard demanded || ((warmLeases > 0 || wantsPrewarm) && lossBudget.allowsWarmth) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let at = demanded ? nextConnectionTime : max(nextConnectionTime, nextWarmConnectionTime)
        if at > now {
            if reconnect != nil, reconnectAt <= at { return }
            reconnect?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.reconnect = nil
                self.connect()
            }
            reconnect = item
            reconnectAt = at
            queue.asyncAfter(deadline: .now() + (at - now), execute: item)
            return
        }
        reconnect?.cancel()
        reconnect = nil
        cancelIdleClose()
        pdfBuffersRequested = false
        trace?(.connectionStarted, nil)
        let board = DocumentLimits.makeBoard()
        guard board != nil || !requiresBoard, let connection = makeConnection() else {
            nextConnectionTime = ProcessInfo.processInfo.systemUptime + backoff
            let warmOnly = !demanded
            finishAll()
            finishPrewarm(false)
            if warmOnly { recordWarmupFailure() }
            let retry = reconnectWhileWarm()
            note("connection unavailable board=\(board != nil) retry=\(retry.map { String(format: "%.2fs", $0) } ?? "none")")
            return
        }
        self.connection = connection
        self.board = board
        self.state = .starting
        generation &+= 1
        let generation = self.generation
        connection.remoteObjectInterface = DocumentLimits.interface()
        connection.exportedInterface = DocumentLimits.progressInterface()
        connection.exportedObject = DocumentProgressReceiver(queue: queue) { [weak self] id, fraction in
            guard let self, self.generation == generation, let active = self.active, active.id == id, !active.cancellation.isCancelled else { return }
            if active.progressReceiver == nil {
                let cancellation = active.cancellation
                let progress = active.progress
                active.progressReceiver = DocumentProgressReceiver(queue: self.callbacks) { _, fraction in
                    guard !cancellation.isCancelled else { return }
                    progress?(fraction)
                }
            }
            active.progressReceiver?.progress(id, fraction: fraction)
        }
        connection.interruptionHandler = { [weak self] in self?.queue.async { [weak self] in self?.lost(generation: generation) } }
        connection.invalidationHandler = { [weak self] in self?.queue.async { [weak self] in self?.lost(generation: generation) } }
        connection.resume()
        guard let proxy = proxy() else { lost(generation: generation, reason: "no proxy"); return }
        if let board { proxy.attachBoard(board) }
        setTimeout(startupTimeout, generation: generation, reason: "startup timeout")
        proxy.ping { [weak self] sandboxed in
            self?.queue.async { [weak self] in
                guard let self, self.generation == generation, self.state == .starting else { return }
                guard sandboxed else {
                    if self.lossBudget.recordSandboxRefusal() { self.note("sandbox refused generation=\(generation); warmth disabled for this process") }
                    self.lost(generation: generation, reason: "sandbox refusal")
                    return
                }
                self.trace?(.sandboxConfirmed, nil)
                self.timeout?.cancel()
                self.timeout = nil
                self.state = .ready
                self.holdWarmthIfNeeded()
                self.pump()
            }
        }
        loadFailurePolicyIfNeeded()
    }

    private func proxy() -> DocumentServiceXPC? {
        if let remoteProxy { return remoteProxy }
        let generation = self.generation
        let proxy = connection?.remoteObjectProxyWithErrorHandler { [weak self] error in
            self?.queue.async { [weak self] in self?.lost(generation: generation, reason: "proxy error \((error as NSError).code)") }
        } as? DocumentServiceXPC
        remoteProxy = proxy
        return proxy
    }

    private static func digest(prefix: String, bytes: UnsafeRawBufferPointer) -> Data {
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        prefix.utf8CString.withUnsafeBytes { _ = CC_SHA256_Update(&context, $0.baseAddress, CC_LONG($0.count)) }
        _ = CC_SHA256_Update(&context, bytes.baseAddress, CC_LONG(bytes.count))
        var result = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        result.withUnsafeMutableBytes { _ = CC_SHA256_Final($0.bindMemory(to: UInt8.self).baseAddress, &context) }
        return result
    }

    private func inputDigest(prefix: String, bytes: UnsafeRawBufferPointer) -> Data {
        #if DEBUG
        testDidHashBytes?(bytes.count)
        #endif
        return Self.digest(prefix: prefix, bytes: bytes)
    }

    static func usesBGRATransport(_ image: CGImage) -> Bool {
        image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little && image.alphaInfo == .premultipliedFirst
    }

    static func drawPixels(image: CGImage, context: CGContext) {
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    static func initializePixels(image: CGImage, context: CGContext, allocationSize: Int) {
        drawPixels(image: image, context: context)
        guard let bytes = context.data else { return }
        let pixelBytes = context.width * 4
        let row = context.bytesPerRow
        if row > pixelBytes {
            for y in 0 ..< context.height {
                memset(bytes.advanced(by: y * row + pixelBytes), 0, row - pixelBytes)
            }
        }
        let count = row * context.height
        if allocationSize > count { memset(bytes.advanced(by: count), 0, allocationSize - count) }
    }

    private static func pixelDigestScratchBytes(_ image: CGImage) -> Int {
        IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, image.width * 4) * min(64, image.height)
    }

    static func makePixelDigestContext(image: CGImage) -> CGContext? {
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, image.width * 4)
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: row) else { return nil }
        for height in [min(64, image.height), 1] {
            if let context = CGContext(data: nil, width: image.width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue), context.data != nil {
                return context
            }
        }
        return nil
    }

    static func pixelDigest(image: CGImage, prefix: String, context: CGContext? = nil, didHashBytes: ((Int) -> Void)? = nil) -> Data? {
        guard let context = context ?? makePixelDigestContext(image: image), let bytes = context.data else { return nil }
        let row = context.bytesPerRow
        var hash = CC_SHA256_CTX()
        CC_SHA256_Init(&hash)
        prefix.utf8CString.withUnsafeBytes { _ = CC_SHA256_Update(&hash, $0.baseAddress, CC_LONG($0.count)) }
        context.setBlendMode(.copy)
        for top in stride(from: 0, to: image.height, by: context.height) {
            memset(bytes, 0, row * context.height)
            context.draw(image, in: CGRect(x: 0, y: context.height - image.height + top, width: image.width, height: image.height))
            let size = row * min(context.height, image.height - top)
            didHashBytes?(size)
            _ = CC_SHA256_Update(&hash, bytes, CC_LONG(size))
        }
        var result = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        result.withUnsafeMutableBytes { _ = CC_SHA256_Final($0.bindMemory(to: UInt8.self).baseAddress, &hash) }
        return result
    }

    private func pixelDigest(image: CGImage, prefix: String, pixels: UnsafeRawBufferPointer?, context: CGContext?) -> Data? {
        if let pixels { return inputDigest(prefix: prefix, bytes: pixels) }
        guard let context else { return nil }
        #if DEBUG
        return Self.pixelDigest(image: image, prefix: prefix, context: context, didHashBytes: testDidHashBytes)
        #else
        return Self.pixelDigest(image: image, prefix: prefix, context: context)
        #endif
    }

    static func pdfDigest(data: Data, page: Int, width: Int, height: Int, includeText: Bool = true) -> Data {
        pdfRequestDigest(payload: data.withUnsafeBytes { digest(prefix: "pdf", bytes: $0) }, page: page, width: width, height: height, includeText: includeText)
    }

    private static func pdfRequestDigest(payload: Data, page: Int, width: Int, height: Int, includeText: Bool) -> Data {
        payload.withUnsafeBytes { digest(prefix: "pdf-request:\(page):\(width):\(height)" + (includeText ? "" : ":image"), bytes: $0) }
    }

    static func nativeIdentityData(_ data: Data, kind: Int32) -> Data {
        if [DocumentNativeKind.favicon.rawValue, DocumentNativeKind.sizedImage.rawValue, DocumentNativeKind.preparedSVG.rawValue, DocumentNativeKind.boundedImage.rawValue].contains(kind), let input = DocumentWire.decode(DocumentFaviconInput.self, data: data), input.isValid { return input.data }
        if kind == DocumentNativeKind.wallpaper.rawValue, let input = DocumentWire.decode(DocumentWallpaperInput.self, data: data), input.isValid { return input.data }
        return data
    }

    private func identify(_ request: Request, pixels: UnsafeRawBufferPointer? = nil) -> Bool {
        if !request.digest.isEmpty { return true }
        switch request.operation {
        case let .receivedPDF(data):
            request.culpritDigest = data.withUnsafeBytes { inputDigest(prefix: "pdf", bytes: $0) }
            request.digest = data.withUnsafeBytes { inputDigest(prefix: "native:\(DocumentNativeKind.receivedPDFPreview.rawValue)", bytes: $0) }
        case let .pdfNatural(data, page, includeText):
            request.culpritDigest = data.withUnsafeBytes { inputDigest(prefix: "pdf", bytes: $0) }
            request.digest = Self.pdfRequestDigest(payload: request.culpritDigest, page: page, width: 0, height: 0, includeText: includeText)
        case let .pdf(data, page, width, height, includeText):
            request.culpritDigest = data.withUnsafeBytes { inputDigest(prefix: "pdf", bytes: $0) }
            request.digest = Self.pdfRequestDigest(payload: request.culpritDigest, page: page, width: width, height: height, includeText: includeText)
        case let .text(data, format, _):
            request.culpritDigest = data.withUnsafeBytes { inputDigest(prefix: "text", bytes: $0) }
            request.digest = data.withUnsafeBytes { inputDigest(prefix: "text:\(format.rawValue)", bytes: $0) }
        case let .native(data, kind, image):
            if [DocumentNativeKind.sizedImage.rawValue, DocumentNativeKind.favicon.rawValue, DocumentNativeKind.receivedPDFPreview.rawValue, DocumentNativeKind.wallpaper.rawValue, DocumentNativeKind.preparedSVG.rawValue, DocumentNativeKind.boundedImage.rawValue].contains(kind) {
                request.culpritDigest = Self.nativeIdentityData(data, kind: kind).withUnsafeBytes { inputDigest(prefix: "pdf", bytes: $0) }
            }
            let bytesDigest = Self.nativeIdentityData(data, kind: kind).withUnsafeBytes { inputDigest(prefix: "native:\(kind)", bytes: $0) }
            if let image {
                guard var digestData = pixelDigest(image: image, prefix: "native-pixels:\(image.width):\(image.height)", pixels: pixels, context: request.pixelDigestContext) else { return false }
                digestData.append(bytesDigest)
                request.digest = digestData.withUnsafeBytes { inputDigest(prefix: "native:\(kind)", bytes: $0) }
            } else {
                request.digest = bytesDigest
            }
        case let .vision(image, _):
            guard let digest = pixelDigest(image: image, prefix: "vision:\(image.width):\(image.height)", pixels: pixels, context: request.pixelDigestContext) else { return false }
            request.digest = digest
        case let .subject(image, _, _, _):
            guard let digest = pixelDigest(image: image, prefix: "subject:\(image.width):\(image.height)", pixels: nil, context: request.pixelDigestContext) else { return false }
            request.digest = digest
        }
        return true
    }

    private func takeSurface(width: Int, height: Int, bgra: Bool) -> IOSurface? {
        reusableSurfaceRelease?.cancel()
        reusableSurfaceRelease = nil
        let surface = reusableSurface
        reusableSurface = nil
        if let surface, surface.width == width, surface.height == height, surface.pixelFormat == (bgra ? 0x42475241 : 0x52474241), DocumentLimits.validSurface(surface) {
            return surface
        }
        return DocumentLimits.makeSurface(width: width, height: height, clear: false, bgra: bgra)
    }

    private func recycleSurface(_ surface: IOSurface) {
        reusableSurfaceRelease?.cancel()
        reusableSurface = surface
        let release = DispatchWorkItem { [weak self] in
            self?.reusableSurface = nil
            self?.reusableSurfaceRelease = nil
        }
        reusableSurfaceRelease = release
        queue.asyncAfter(deadline: .now() + 1, execute: release)
    }

    private func loadFailurePolicyIfNeeded() {
        if !failurePolicyLoaded {
            failurePolicy = DocumentFailurePolicy(file: poisonFile)
            failurePolicyLoaded = true
        }
    }

    private func prepare(_ request: Request) -> Bool {
        loadFailurePolicyIfNeeded()
        let image: CGImage?
        switch request.operation {
        case let .pdf(_, _, width, height, _):
            request.surface = DocumentLimits.makeSurface(width: width, height: height)
            guard request.surface != nil else { return false }
            image = nil
        case let .native(_, _, value): image = value
        case let .subject(value, _, space, _):
            guard let surface = DocumentLimits.makeSurface(width: value.width, height: value.height, clear: false, bgra: Self.usesBGRATransport(value)), let context = DocumentLimits.context(surface, colorSpace: space), let scratch = Self.makePixelDigestContext(image: value) else { return false }
            Self.initializePixels(image: value, context: context, allocationSize: surface.allocationSize)
            request.surface = surface
            request.pixelDigestContext = scratch
            return !failurePolicy.hasAnyPoison || identify(request)
        case let .vision(value, _):
            #if DEBUG
            if testRecognizeWithoutSurface != nil {
                guard let context = Self.makePixelDigestContext(image: value) else { return false }
                request.pixelDigestContext = context
                return !failurePolicy.hasAnyPoison || identify(request)
            }
            #endif
            if proxy()?.recognizePixels != nil, let pixels = DocumentRecognitionPixels.snapshot(value),
               let scratch = Self.makePixelDigestContext(image: value) {
                request.pixelSnapshot = pixels
                request.pixelDigestContext = scratch
                return !failurePolicy.hasAnyPoison || identify(request)
            }
            image = value
        case .receivedPDF, .pdfNatural, .text: image = nil
        }
        if let image {
            let bgra: Bool
            if case .vision = request.operation { bgra = Self.usesBGRATransport(image) } else { bgra = false }
            guard let surface = takeSurface(width: image.width, height: image.height, bgra: bgra), let context = DocumentLimits.context(surface) else { return false }
            Self.initializePixels(image: image, context: context, allocationSize: surface.allocationSize)
            request.surface = surface
            let pixels = UnsafeRawBufferPointer(start: surface.baseAddress, count: surface.bytesPerRow * surface.height)
            let hasPoison = failurePolicy.hasAnyPoison
            if hasPoison && !bgra { return identify(request, pixels: pixels) }
            let scratch: CGContext?
            #if DEBUG
            if let makeContext = testMakePixelDigestContext { scratch = makeContext(image) }
            else { scratch = Self.makePixelDigestContext(image: image) }
            #else
            scratch = Self.makePixelDigestContext(image: image)
            #endif
            guard let scratch else { return false }
            request.pixelDigestContext = scratch
            return !hasPoison || identify(request)
        } else {
            reusableSurface = nil
            reusableSurfaceRelease?.cancel()
            reusableSurfaceRelease = nil
            if failurePolicy.hasAnyPoison { return identify(request) }
        }
        return true
    }

    private func prepareRecognitionWhileStarting() {
        guard state == .starting else { return }
        while let request = requests.first {
            guard case .vision = request.operation else { return }
            guard !request.cancellation.isCancelled, request.prepared || prepare(request), !failurePolicy.contains(request.digest) else {
                finish(request, reply: nil)
                continue
            }
            request.prepared = true
            return
        }
    }

    private func prepareForDispatch(_ request: Request) -> Bool {
        guard request.prepared else { return prepare(request) }
        return !request.digest.isEmpty || !failurePolicy.hasAnyPoison || identify(request)
    }

    private func pump() {
        let preempting = preemptsWarmup && requests.contains(where: { !$0.cancellation.isCancelled })
        guard state == .ready, active == nil, awaitingNaturalDelivery == nil, !warming || preempting, !preparingPDFBuffers else { return }
        if wantsPrewarm, preempting, !warming {
            finishPrewarm(true)
        }
        if wantsPrewarm, !warming {
            if lossBudget.allowsWarmth {
                startPrewarm()
                if warming { return }
            } else {
                finishPrewarm(false)
            }
        }
        while let request = requests.first {
            guard !request.cancellation.isCancelled, prepareForDispatch(request), !failurePolicy.contains(request.digest), !failurePolicy.contains(request.culpritDigest) else { finish(request, reply: nil); continue }
            if case .receivedPDF = request.operation, prepareReceivedPDFBuffersIfNeeded() { return }
            let marker = board.flatMap { DocumentLimits.boardAddress($0) }
            guard let proxy = proxy(), marker != nil || !requiresBoard else { lost(generation: generation, reason: "board unavailable"); return }
            marker?.pointee = DocumentLimits.boardSlotIdle
            active = request
            let generation = self.generation
            let receiveParts: (Data?, IOSurface?, NSData?) -> Void = { [weak self, weak request] data, surface, pixels in
                self?.queue.async { [weak self, weak request] in
                    guard let self, let request, self.generation == generation, self.active === request else { return }
                    self.trace?(.replyDequeued, request.id)
                    self.timeout?.cancel()
                    self.timeout = nil
                    self.active = nil
                    if let surface {
                        IOSurfaceRemoveAllValues(surface)
                        request.surface = surface
                    }
                    if case .pdfNatural = request.operation { self.awaitingNaturalDelivery = request.id }
                    self.finish(request, reply: data, pixels: pixels)
                    self.pump()
                }
            }
            let receive: (Data?, IOSurface?) -> Void = { receiveParts($0, $1, nil) }
            let reply: (Data?) -> Void = { receive($0, nil) }
            setTimeout(responseTimeout, generation: generation)
            trace?(.requestSent, request.id)
            switch request.operation {
            case let .receivedPDF(data):
                if !receivedPDFBuffers.isEmpty, let render = proxy.renderReceivedPDFBuffer {
                    let buffers = receivedPDFBuffers
                    render(data, request.id) { metadata, index, pixels in
                        if index == -1 {
                            receiveParts(metadata, nil, pixels)
                        } else if buffers.indices.contains(Int(index)), metadata != nil, pixels == nil {
                            receiveParts(metadata, buffers[Int(index)], nil)
                        } else {
                            receiveParts(Data([255]), nil, nil)
                        }
                    }
                } else if let render = proxy.renderReceivedPDFMappedPreview {
                    render(data, request.id) { receiveParts($0, nil, $1) }
                } else if warmed, let render = proxy.renderReceivedPDFSurface {
                    render(data, request.id) { receive($0, $1) }
                } else if let render = proxy.renderReceivedPDFPreview {
                    render(data, request.id) { receiveParts($0, nil, $1) }
                } else if let render = proxy.renderReceivedPDFSurface {
                    render(data, request.id) { receive($0, $1) }
                } else {
                    proxy.parseNative(data, request: request.id, kind: DocumentNativeKind.receivedPDFPreview.rawValue, surface: nil, reply: reply)
                }
            case let .pdfNatural(data, page, includeText): proxy.renderPDFNatural(data, request: request.id, page: Int32(page), includeText: includeText, reply: receive)
            case let .pdf(data, page, width, height, includeText): proxy.renderPDF(data, request: request.id, page: Int32(page), width: Int32(width), height: Int32(height), surface: request.surface!, includeText: includeText, reply: reply)
            case let .text(data, format, lockdown):
                if let lockdown {
                    guard let parse = proxy.importLockdownMarkdown else { reply(nil); break }
                    parse(data, request.id, format == .streamingMarkdown, lockdown.imageWithAlt, lockdown.image, reply)
                } else {
                    proxy.importText(data, request: request.id, format: format.rawValue, reply: reply)
                }
            case let .native(data, kind, _): proxy.parseNative(data, request: request.id, kind: kind, surface: request.surface, reply: reply)
            case let .subject(_, point, _, colorSpace):
                guard let lift = proxy.liftSubject, let surface = request.surface else { reply(nil); break }
                request.surface = nil
                lift(surface, request.id, colorSpace, point.map { Double($0.x) } ?? -1, point.map { Double($0.y) } ?? -1, receive)
            case let .vision(image, mode):
                #if DEBUG
                if let testRecognizeWithoutSurface { testRecognizeWithoutSurface(mode, reply); break }
                #endif
                if let pixels = request.pixelSnapshot, let recognize = proxy.recognizePixels {
                    recognize(pixels.data, Int32(pixels.offset), request.id, Int32(image.width), Int32(image.height), Int32(image.bytesPerRow), Self.usesBGRATransport(image), mode.rawValue, request.progress != nil, reply)
                } else {
                    proxy.recognize(request.surface!, request: request.id, mode: mode.rawValue, reportProgress: request.progress != nil, reply: reply)
                }
            }
            return
        }
        scheduleIdleClose()
    }

    private func prepareReceivedPDFBuffersIfNeeded() -> Bool {
        guard lazyPDFBuffers, prewarmsPDFBuffers, receivedPDFBuffers.isEmpty, !pdfBuffersRequested, let prepare = proxy()?.prepareReceivedPDFBuffers, proxy()?.renderReceivedPDFBuffer != nil else { return false }
        pdfBuffersRequested = true
        preparingPDFBuffers = true
        let generation = self.generation
        setTimeout(warmupTimeout, generation: generation, reason: "PDF buffer timeout")
        prepare { [weak self] buffers in
            self?.queue.async { [weak self] in
                guard let self, self.generation == generation, self.preparingPDFBuffers else { return }
                self.preparingPDFBuffers = false
                self.timeout?.cancel()
                self.timeout = nil
                if let buffers, buffers.count == 2, buffers.allSatisfy(DocumentReceivedPDFWire.validBuffer), IOSurfaceGetID(buffers[0]) != IOSurfaceGetID(buffers[1]) {
                    for buffer in buffers { _ = buffer.baseAddress }
                    self.receivedPDFBuffers = buffers
                }
                self.pump()
            }
        }
        return true
    }

    func trimForMemoryPressure() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.canCloseIdle {
                self.closeIdle(reason: "memory pressure")
            } else if !self.receivedPDFBuffers.isEmpty, self.active == nil, self.lazyPDFBuffers {
                self.receivedPDFBuffers.removeAll()
                self.pdfBuffersRequested = false
                self.proxy()?.releaseReceivedPDFBuffers?()
                self.note("memory pressure released PDF buffers generation=\(self.generation)")
            }
        }
        recognitionClient?.trimForMemoryPressure()
        subjectClient?.trimForMemoryPressure()
    }

    private var canCloseIdle: Bool {
        state != .stopped && requests.isEmpty && active == nil && awaitingNaturalDelivery == nil && warmLeases == 0 && warmCompletions.isEmpty && !warming && !preparingPDFBuffers
    }

    private func cancelIdleClose() {
        idleClose?.cancel()
        idleClose = nil
    }

    private func scheduleIdleClose() {
        cancelIdleClose()
        guard let idleTimeout, canCloseIdle else { return }
        let generation = self.generation
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.generation == generation, self.canCloseIdle else { return }
            self.idleClose = nil
            self.closeIdle(reason: "idle")
        }
        idleClose = item
        queue.asyncAfter(deadline: .now() + idleTimeout, execute: item)
    }

    private func closeIdle(reason: String) {
        guard canCloseIdle else { return }
        note("\(reason) close generation=\(generation)")
        cancelIdleClose()
        generation &+= 1
        state = .stopped
        receivedPDFBuffers.removeAll()
        pdfBuffersRequested = false
        warmthHeld = false
        warmed = false
        timeout?.cancel()
        timeout = nil
        remoteProxy = nil
        let connection = self.connection
        self.connection = nil
        board = nil
        reusableSurface = nil
        reusableSurfaceRelease?.cancel()
        reusableSurfaceRelease = nil
        connection?.invalidate()
    }

    var isConnected: Bool {
        queue.sync { state != .stopped }
    }

    private func note(_ text: String) {
        let line = "DocumentClient[\(name)] " + text
        lifecycleLog?(line)
        Self.log?(line)
    }

    private func recordWarmupFailure() {
        if lossBudget.recordWarmupFailure() {
            note("warmup breaker open after \(DocumentLossBudget.maximumWarmupFailures) failures; warm reconnects stop for this process")
        }
    }

    private func setTimeout(_ interval: TimeInterval, generation: UInt64, reason: String = "reply timeout") {
        timeout?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.lost(generation: generation, reason: reason) }
        timeout = item
        queue.asyncAfter(deadline: .now() + interval, execute: item)
    }

    private func lost(generation: UInt64, reason: String = "interrupted") {
        guard self.generation == generation, state != .stopped else { return }
        let wasStarting = state == .starting
        let wasWarming = warming || preparingPDFBuffers
        let phase = wasStarting ? "starting" : warming ? "warming" : preparingPDFBuffers ? "buffers" : active != nil ? "active" : "idle"
        self.generation &+= 1
        state = .stopped
        cancelIdleClose()
        receivedPDFBuffers.removeAll()
        preparingPDFBuffers = false
        warmthHeld = false
        timeout?.cancel()
        timeout = nil
        remoteProxy = nil
        connection?.invalidate()
        connection = nil
        var poisoned = false
        var suspected = false
        if let active {
            let slot = board.flatMap({ DocumentLimits.boardAddress($0) })?.pointee
            var culprit = slot == DocumentLimits.boardSlotCulprit
            let suspect = slot == DocumentLimits.boardSlotSuspect
            #if DEBUG
            if !requiresBoard, let testCulpritMarker { culprit = testCulpritMarker() }
            #endif
            if culprit, identify(active) {
                failurePolicy.record(active.culpritDigest.isEmpty ? active.digest : active.culpritDigest)
                poisoned = true
            } else if suspect, identify(active) {
                let key = active.culpritDigest.isEmpty ? active.digest : active.culpritDigest
                suspected = true
                if suspectStrikes.remove(key) != nil {
                    failurePolicy.record(key)
                    poisoned = true
                } else {
                    if suspectStrikes.count >= Self.maximumSuspectStrikes, let first = suspectStrikes.first { suspectStrikes.remove(first) }
                    suspectStrikes.insert(key)
                }
            }
            self.active = nil
            finish(active, reply: nil)
        }
        board = nil
        reusableSurface = nil
        reusableSurfaceRelease?.cancel()
        reusableSurfaceRelease = nil
        nextConnectionTime = ProcessInfo.processInfo.systemUptime + backoff
        let warmupFailed = wasWarming || (wasStarting && requests.isEmpty)
        finishPrewarm(false)
        if warmupFailed { recordWarmupFailure() }
        if wasStarting { finishAll() }
        else if !requests.isEmpty { connect() }
        let retry = reconnectWhileWarm()
        note("lost generation=\(generation) phase=\(phase) reason=\(reason) poisoned=\(poisoned) suspected=\(suspected) queued=\(requests.count) leases=\(warmLeases) warmFailures=\(lossBudget.failureCount) warmRetry=\(retry.map { String(format: "%.2fs", $0) } ?? "none")")
    }

    private func warmReconnectDelay() -> TimeInterval {
        let exponent = Double(min(max(warmLosses - 1, 0), 16))
        return min(maximumWarmRetryInterval, warmRetryInterval * pow(2, exponent))
    }

    @discardableResult
    private func reconnectWhileWarm() -> TimeInterval? {
        guard warmLeases > 0, lossBudget.allowsWarmth else { return nil }
        wantsPrewarm = parserWarmLeases > 0
        warmLosses += 1
        let delay = warmReconnectDelay()
        nextWarmConnectionTime = max(nextWarmConnectionTime, ProcessInfo.processInfo.systemUptime + delay)
        connect()
        return delay
    }

    private func finish(_ request: Request, reply: Data?, pixels: NSData? = nil) {
        guard let index = requests.firstIndex(where: { $0 === request }) else { return }
        requests.remove(at: index)
        let (valid, completion) = request.completion(reply, request.surface, pixels)
        trace?(.replyDecoded, request.id)
        if case .receivedPDF = request.operation, request.surface != nil {
            proxy()?.acknowledgeReceivedPDFSurface?(request.id)
        }
        if !valid, identify(request) {
            failurePolicy.record(request.digest)
            note("poison recorded for a rejected reply request=\(request.id)")
        }
        if valid, reply != nil { warmLosses = 0 }
        if valid, reply != nil, let surface = request.surface {
            switch request.operation {
            case .vision, .native: recycleSurface(surface)
            default: break
            }
        }
        request.pixelDigestContext = nil
        let progressReceiver = request.progressReceiver
        let cancellation = request.cancellation
        let cost = request.cost
        let id = request.id
        let natural: Bool
        if case .pdfNatural = request.operation { natural = true } else { natural = false }
        callbacks.async { [weak self, admissionState] in
            _ = progressReceiver
            admissionState.release(cost)
            if let self {
                if natural {
                    self.queue.async { [weak self] in
                        guard let self, self.awaitingNaturalDelivery == id else { return }
                        self.awaitingNaturalDelivery = nil
                        self.pump()
                    }
                }
            }
            if !cancellation.isCancelled {
                self?.trace?(.completionDelivered, id)
                completion()
            }
        }
    }

    private func finishAll() {
        for request in requests { finish(request, reply: nil) }
    }

    var admittedRequestCount: Int {
        admission.lock()
        defer { admission.unlock() }
        return admittedCount
    }

    var admittedRequestBytes: Int {
        admission.lock()
        defer { admission.unlock() }
        return admittedBytes
    }
}

enum DocumentMemoryPressure {
    private static let source: DispatchSourceMemoryPressure = {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler {
            DocumentClient.shared.trimForMemoryPressure()
            DocumentClient.fast.trimForMemoryPressure()
        }
        source.resume()
        return source
    }()

    static func install() {
        _ = source
    }
}
