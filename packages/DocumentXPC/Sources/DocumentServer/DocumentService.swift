import Foundation
import IOSurface
import Vision
import Darwin
import DocumentImportCore
import DocumentMessages
import DocumentPreviewCore
import DocumentXPC
import ServiceSandbox

public final class DocumentService: NSObject, NSXPCListenerDelegate {
    public static func run() -> Never {
        DocumentCrashMarker.install()
        let service = DocumentService()
        service.exitsWhenUnused = true
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) { listener.resume() }
        _exit(EXIT_FAILURE)
    }

    private let requiresSandbox: Bool
    private let lock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]
    private var exitWorkItem: DispatchWorkItem?
    private var exitGeneration: UInt64 = 0
    var exitsWhenUnused = false
    var unusedGrace: TimeInterval = 2
    var terminate: () -> Void = { _exit(EXIT_SUCCESS) }

    public init(requiresSandbox: Bool = true) {
        self.requiresSandbox = requiresSandbox
        super.init()
        DocumentWatchdog.shared.start()
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let key = ObjectIdentifier(connection)
        lock.lock()
        guard connections.count < 16 else { lock.unlock(); return false }
        exitGeneration &+= 1
        exitWorkItem?.cancel()
        exitWorkItem = nil
        connections[key] = connection
        lock.unlock()
        let session = DocumentSession(sandboxed: !requiresSandbox || ServiceSandbox.isActive, connection: connection)
        connection.exportedInterface = DocumentLimits.interface()
        connection.exportedObject = session
        connection.remoteObjectInterface = DocumentLimits.progressInterface()
        connection.invalidationHandler = { [weak self, weak session] in
            session?.invalidate()
            guard let self else { return }
            self.lock.lock()
            self.connections.removeValue(forKey: key)
            if self.connections.isEmpty { self.scheduleExitIfUnusedLocked() }
            self.lock.unlock()
        }
        connection.interruptionHandler = { [weak session] in session?.invalidate() }
        connection.resume()
        return true
    }

    private func scheduleExitIfUnusedLocked() {
        guard exitsWhenUnused else { return }
        exitGeneration &+= 1
        let generation = exitGeneration
        exitWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let shouldTerminate = self.exitGeneration == generation && self.connections.isEmpty
            if shouldTerminate {
                self.exitWorkItem = nil
                self.terminate()
            }
            self.lock.unlock()
        }
        exitWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + unusedGrace, execute: item)
    }
}

final class DocumentSession: NSObject, DocumentServiceXPC {
    private static let queue = DispatchQueue(label: "org.telegram.Document.parse", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private static let admission = DocumentRequestLane()
    private static let subjectQueue = DispatchQueue(label: "org.telegram.Document.subject", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private static let subjectAdmission = DocumentRequestLane()
    private let sandboxed: Bool
    private weak var connection: NSXPCConnection?
    private let lock = NSLock()
    private var board: IOSurface?
    private let session = DocumentRequestSession()
    private var warmupRequests: [VNRequest] = []
    private var warmthReply: (() -> Void)?
    private let warmup = DocumentServiceWarmup()
    private let recognitionRuntime: Any?
    private let previews: DocumentPreviewProviders<DocumentPixelSource, IOSurface>
    private let receivedPDFSurfaceLease = DocumentReceivedPDFSurfaceLease<IOSurface>()
    private var receivedPDFBufferStorage: DocumentReceivedPDFBufferPool<IOSurface>?
    private var receivedPDFBuffers: DocumentReceivedPDFBufferPool<IOSurface>? {
        lock.lock()
        defer { lock.unlock() }
        return receivedPDFBufferStorage
    }
    #if DEBUG
    var testMarker: DocumentMarker?
    static var testSubjectWarmupEntered: (() -> Void)?
    static var testLiftReceived: (() -> Void)?
    #endif

    init(sandboxed: Bool, connection: NSXPCConnection? = nil) {
        self.sandboxed = sandboxed
        self.connection = connection
        if #available(macOS 10.15, *) { recognitionRuntime = DocumentRecognitionRuntime() } else { recognitionRuntime = nil }
        previews = .native(runtime: recognitionRuntime)
    }

    func invalidate() {
        session.invalidate()
        lock.lock()
        let requests = warmupRequests
        let warmthReply = self.warmthReply
        self.warmthReply = nil
        receivedPDFBufferStorage = nil
        lock.unlock()
        warmthReply?()
        cancelVisionRequests(requests)
        receivedPDFSurfaceLease.clear()
    }

    func ping(reply: @escaping (Bool) -> Void) { reply(sandboxed) }

    func retainWarmth(reply: @escaping () -> Void) {
        lock.lock()
        guard sandboxed, !session.isInvalidated else { lock.unlock(); reply(); return }
        let previous = warmthReply
        warmthReply = reply
        lock.unlock()
        previous?()
    }

    func releaseWarmth() {
        lock.lock()
        let reply = warmthReply
        warmthReply = nil
        lock.unlock()
        reply?()
    }

    func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) {
        prewarm(parts: recognition ? [.pdf, .text, .vision] : [.pdf, .text], reply: reply)
    }

    func prewarmParts(_ parts: Int32, reply: @escaping (Bool) -> Void) {
        let parts = DocumentWarmupParts(rawValue: parts)
        guard !parts.isEmpty, DocumentWarmupParts.all.isSuperset(of: parts) else { reply(false); return }
        prewarm(parts: parts, reply: reply)
    }

    private func prewarm(parts: DocumentWarmupParts, reply: @escaping (Bool) -> Void) {
        guard sandboxed, !session.isInvalidated else { reply(false); return }
        (parts == .subject ? Self.subjectQueue : Self.queue).async { [self] in
            guard !session.isInvalidated else { reply(false); return }
            let ready = DocumentWatchdog.shared.guarded(marker: nil, lane: parts == .subject ? 1 : 0) {
                if parts.contains(.pdf), !warmup.preparePDF() { return false }
                if parts.contains(.text), !warmup.prepareText() { return false }
                if parts.contains(.contact), !warmup.prepareContact() { return false }
                if parts.contains(.subject) {
                    #if DEBUG
                    Self.testSubjectWarmupEntered?()
                    #endif
                    guard #available(macOS 14.0, *), warmup.prepareSubject(register: { [weak self] requests in self?.registerWarmup(requests) }) else { return false }
                }
                if parts.contains(.vision), #available(macOS 10.15, *), let runtime = recognitionRuntime as? DocumentRecognitionRuntime {
                    return warmup.prepareRecognition(runtime: runtime)
                }
                return true
            }
            reply(ready && !session.isInvalidated)
        }
    }

    func attachBoard(_ board: IOSurface) {
        guard DocumentLimits.boardWord(board) != nil else { return }
        lock.lock()
        if session.isIdle { self.board = board }
        lock.unlock()
    }

    func cancel(_ request: Int64) {
        session.cancel(request)
    }

    private func perform<T>(request: Int64, main: Bool = false, subject: Bool = false, empty: T?, reply: @escaping (T?) -> Void, body: @escaping () -> T?) {
        lock.lock()
        var marker = board.flatMap(DocumentMarker.init)
        #if DEBUG
        if marker == nil { marker = testMarker }
        #endif
        guard sandboxed, let marker, session.begin(request) else { lock.unlock(); reply(nil); return }
        lock.unlock()
        session.run(in: subject ? Self.subjectAdmission : Self.admission, on: main ? DispatchQueue.main : subject ? Self.subjectQueue : Self.queue, discarded: { [recognitionRuntime] in
            if #available(macOS 10.15, *) { (recognitionRuntime as? DocumentRecognitionRuntime)?.reset() }
        }, body: {
            DocumentWatchdog.shared.guarded(marker: marker, lane: subject ? 1 : 0, body) ?? empty
        }, reply: reply)
    }

    private func perform(request: Int64, main: Bool = false, reply: @escaping (Data?) -> Void, body: @escaping () -> Data?) {
        perform(request: request, main: main, empty: Data(), reply: reply, body: body)
    }

    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, page >= 0, DocumentLimits.validSurface(surface), surface.width == Int(width), surface.height == Int(height) else { reply(nil); return }
        perform(request: request, reply: reply) {
            DocumentParser.renderPDF(data: data, page: Int(page), width: Int(width), height: Int(height), surface: surface, includeText: includeText).flatMap { DocumentWire.encode($0) }
        }
    }

    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) {
        guard let page = DocumentPageRequest(data: data, page: Int(page), includeText: includeText) else { reply(nil, nil); return }
        perform(request: request, empty: nil, reply: { reply($0, nil) }) { [previews] in
            previews.render(page).data
        }
    }

    func renderReceivedPDFPreview(_ data: Data, request: Int64, reply: @escaping (Data?, NSData?) -> Void) {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, DocumentReceivedMedia.requiresPDFService(data, isLocal: false) else { reply(nil, nil); return }
        perform(request: request, empty: (metadata: Data(), pixels: NSData()), reply: { reply($0?.metadata, $0?.pixels) }) {
            DocumentParser.renderReceivedPDFPreviewParts(data: data)
        }
    }

    func renderReceivedPDFMappedPreview(_ data: Data, request: Int64, reply: @escaping (Data?, NSData?) -> Void) {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, DocumentReceivedMedia.requiresPDFService(data, isLocal: false) else { reply(nil, nil); return }
        perform(request: request, empty: nil as (metadata: Data, pixels: NSData)?, reply: { reply($0?.metadata, $0?.pixels) }) {
            var rejected = false
            if let parts = DocumentParser.renderReceivedPDFMappedPreviewParts(data: data, rejected: { rejected = true }) { return parts }
            return rejected ? (metadata: Data(), pixels: NSData()) : nil
        }
    }

    func releaseReceivedPDFBuffers() {
        Self.queue.async { [self] in
            lock.lock()
            receivedPDFBufferStorage = nil
            lock.unlock()
        }
    }

    func prepareReceivedPDFBuffers(reply: @escaping ([IOSurface]?) -> Void) {
        Self.queue.async { [self] in
            lock.lock()
            let allowed = sandboxed && !session.isInvalidated
            let existing = receivedPDFBufferStorage
            lock.unlock()
            guard allowed else { reply(nil); return }
            if let existing { reply(existing.buffers); return }
            guard let first = DocumentReceivedPDFWire.makeBuffer(), let second = DocumentReceivedPDFWire.makeBuffer() else { reply(nil); return }
            let pool = DocumentReceivedPDFBufferPool([first, second])
            lock.lock()
            let deliver = !session.isInvalidated
            if deliver { receivedPDFBufferStorage = pool }
            lock.unlock()
            reply(deliver ? pool.buffers : nil)
        }
    }

    func renderReceivedPDFBuffer(_ data: Data, request: Int64, reply: @escaping (Data?, Int32, NSData?) -> Void) {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, DocumentReceivedMedia.requiresPDFService(data, isLocal: false) else { reply(nil, -1, nil); return }
        let pool = receivedPDFBuffers
        perform(request: request, empty: nil as (metadata: Data, index: Int32, pixels: NSData?)?, reply: { result in
            if result?.index == -1 || result == nil { pool?.abandon(request: request) }
            reply(result?.metadata, result?.index ?? -1, result?.pixels)
        }) {
            let slot = pool?.take(request: request, available: { !$0.isInUse })
            var rejected = false
            if let result = DocumentParser.renderReceivedPDFBufferedPreviewParts(data: data, buffer: slot?.buffer, rejected: { rejected = true }) {
                return (result.metadata, result.pixels == nil ? Int32(slot!.index) : -1, result.pixels)
            }
            return rejected ? (Data(), -1, nil) : nil
        }
    }

    func renderReceivedPDFSurface(_ data: Data, request: Int64, reply: @escaping (Data?, IOSurface?) -> Void) {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, DocumentReceivedMedia.requiresPDFService(data, isLocal: false) else { reply(nil, nil); return }
        perform(request: request, empty: nil as (metadata: Data, surface: IOSurface?)?, reply: { reply($0?.metadata, $0?.surface) }) { [self] in
            var rejected = false
            let reusable = receivedPDFSurfaceLease.take { !$0.isInUse }
            if let result = DocumentParser.renderReceivedPDFSurface(data: data, reusing: reusable, rejected: { rejected = true }) {
                receivedPDFSurfaceLease.store(result.surface, request: request)
                return (metadata: result.metadata, surface: result.surface)
            }
            return rejected ? (metadata: Data(), surface: nil) : nil
        }
    }

    func acknowledgeReceivedPDFSurface(_ request: Int64) {
        receivedPDFSurfaceLease.acknowledge(request: request)
        receivedPDFBuffers?.acknowledge(request: request)
    }

    func importLockdownMarkdown(_ data: Data, request: Int64, arriving: Bool, imageWithAlt: String, image: String, reply: @escaping (Data?) -> Void) {
        let lockdown = DocumentMarkdownLockdown(imageWithAlt: imageWithAlt, image: image)
        guard !data.isEmpty, data.count <= DocumentTextPolicy.maximumInputBytes, lockdown.isValid else { reply(nil); return }
        perform(request: request, reply: reply) {
            DocumentImporter.inlineMarkdown(data, format: arriving ? .streamingMarkdown : .inlineMarkdown, lockdown: lockdown).flatMap { DocumentWire.encode($0) }
        }
    }

    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        guard !data.isEmpty, let format = DocumentTextFormat(rawValue: format), data.count <= format.maximumBytes else { reply(nil); return }
        perform(request: request, main: format.sourceFormat == .html, reply: reply) {
            if format == .preparedMarkdown {
                guard #available(macOS 12.0, *) else { return nil }
                return DocumentParser.importPreparedMarkdown(data: data).flatMap { DocumentWire.encode($0) }
            }
            if format.isInlineMarkdown {
                return DocumentImporter.inlineMarkdown(data, format: format).flatMap { DocumentWire.encode($0) }
            }
            if format.sourceFormat == .markdown {
                guard #available(macOS 12.0, *) else { return nil }
                return DocumentParser.importMarkdown(data: data, sanitized: format.isSanitized).flatMap { DocumentWire.encode($0) }
            }
            return DocumentParser.importText(data: data, format: format).flatMap { DocumentWire.encode($0) }
        }
    }

    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, DocumentNativeKind(rawValue: kind) != nil, surface.map(DocumentLimits.validSurface) ?? (kind != 2) else { reply(nil); return }
        guard kind != DocumentNativeKind.contact.rawValue || (surface == nil && data.count <= DocumentLimits.maximumContactBytes) else { reply(nil); return }
        perform(request: request, reply: reply) {
            DocumentNativeParser.parse(data: data, kind: kind, surface: surface)
        }
    }

    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        guard DocumentLimits.validSurface(surface), let mode = DocumentRecognitionMode(rawValue: mode) else { reply(nil); return }
        recognize(.surface(surface), request: request, mode: mode, reportProgress: reportProgress, reply: reply)
    }

    func recognizePixels(_ pixels: NSData, offset: Int32, request: Int64, width: Int32, height: Int32, bytesPerRow: Int32, bgra: Bool, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        guard DocumentRecognitionPixels.valid(pixels, offset: Int(offset), width: Int(width), height: Int(height), bytesPerRow: Int(bytesPerRow)), let mode = DocumentRecognitionMode(rawValue: mode) else { reply(nil); return }
        recognize(.mapped(pixels, offset: Int(offset), width: Int(width), height: Int(height), bytesPerRow: Int(bytesPerRow), bgra: bgra), request: request, mode: mode, reportProgress: reportProgress, reply: reply)
    }

    func liftSubject(_ surface: IOSurface, request: Int64, colorSpace: Data, x: Double, y: Double, reply: @escaping (Data?, IOSurface?) -> Void) {
        guard DocumentLimits.validSurface(surface), DocumentSubjectWire.validInput(width: surface.width, height: surface.height), let space = DocumentSubjectWire.decode(colorSpace) else { reply(nil, nil); return }
        #if DEBUG
        Self.testLiftReceived?()
        #endif
        lock.lock()
        let warming = warmupRequests
        lock.unlock()
        cancelVisionRequests(warming)
        let point: CGPoint? = DocumentLimits.validPoint(x: x, y: y) ? CGPoint(x: x, y: y) : nil
        perform(request: request, subject: true, empty: nil as (metadata: Data, surface: IOSurface?)?, reply: { reply($0?.metadata, $0?.surface) }) { [self] in
            let context = DocumentPreviewContext(register: session.register)
            switch previews.liftSubject(.surface(surface, colorSpace: space), point: point, context: context) {
            case let .value(result): return DocumentWire.encode(result.subject).map { ($0, result.pixels) }
            case .rejected: return (Data(), nil)
            case .unavailable: return nil
            }
        }
    }

    private func registerWarmup(_ requests: [VNRequest]) {
        lock.lock()
        warmupRequests = requests
        let cancel = session.isInvalidated
        lock.unlock()
        if cancel { cancelVisionRequests(requests) }
    }

    private func recognize(_ pixels: DocumentPixelSource, request: Int64, mode: DocumentRecognitionMode, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        recognize(request: request, reply: reply) { [self] in
            let transport = reportProgress ? DocumentRecognitionProgress { [weak self] fraction in
                guard let self, self.session.isActive(request) else { return }
                (self.connection?.remoteObjectProxy as? DocumentProgressXPC)?.progress(request, fraction: fraction)
            } : nil
            let context = DocumentPreviewContext(progress: transport.map { transport in { transport.update($0) } }, register: session.register)
            return previews.recognize(pixels, mode: mode, context: context).data
        }
    }

    func recognize(request: Int64, reply: @escaping (Data?) -> Void, body: @escaping () -> Data?) {
        perform(request: request, empty: nil, reply: reply, body: body)
    }
}

func cancelVisionRequests(_ requests: [VNRequest]) {
    if #available(macOS 10.15, *) {
        requests.forEach { $0.cancel() }
    }
}
