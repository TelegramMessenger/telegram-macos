import Foundation
import IOSurface
import Security
import Vision
import Darwin
import DocumentXPC
import DocumentTextCore

private final class DocumentAdmission {
    private let lock = NSLock()
    private var running = false
    private var pending: [(DispatchQueue, () -> Void)] = []

    func submit(on queue: DispatchQueue, _ operation: @escaping () -> Void) -> Bool {
        lock.lock()
        if running {
            guard pending.count < 15 else { lock.unlock(); return false }
            pending.append((queue, operation))
            lock.unlock()
        } else {
            running = true
            lock.unlock()
            queue.async(execute: operation)
        }
        return true
    }

    func finish() {
        lock.lock()
        let next: (DispatchQueue, () -> Void)?
        if pending.isEmpty {
            running = false
            next = nil
        } else {
            next = pending.removeFirst()
        }
        lock.unlock()
        if let (queue, operation) = next { queue.async(execute: operation) }
    }
}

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
        let session = DocumentSession(sandboxed: !requiresSandbox || DocumentSandbox.isSandboxed, connection: connection)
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
    private static let admission = DocumentAdmission()
    private static let subjectQueue = DispatchQueue(label: "org.telegram.Document.subject", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private static let subjectAdmission = DocumentAdmission()
    private let sandboxed: Bool
    private weak var connection: NSXPCConnection?
    private let lock = NSLock()
    private var board: IOSurface?
    private var active: Int64?
    private var cancelled = false
    private var invalidated = false
    private var requests: [VNRequest] = []
    private var warmupRequests: [VNRequest] = []
    private var warmthReply: (() -> Void)?
    private let warmup = DocumentServiceWarmup()
    private var runtimeStorage: Any?
    @available(macOS 10.15, *)
    private var recognitionRuntime: DocumentRecognitionRuntime {
        if let runtime = runtimeStorage as? DocumentRecognitionRuntime { return runtime }
        let runtime = DocumentRecognitionRuntime()
        runtimeStorage = runtime
        return runtime
    }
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
    }

    func invalidate() {
        lock.lock()
        invalidated = true
        cancelled = true
        let requests = self.requests + warmupRequests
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
        guard sandboxed, !invalidated else { lock.unlock(); reply(); return }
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
        lock.lock()
        let allowed = sandboxed && !invalidated
        lock.unlock()
        guard allowed else { reply(false); return }
        (parts == .subject ? Self.subjectQueue : Self.queue).async { [self] in
            lock.lock()
            let allowed = !invalidated
            lock.unlock()
            guard allowed else { reply(false); return }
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
                if parts.contains(.vision), #available(macOS 10.15, *) {
                    return warmup.prepareRecognition(runtime: recognitionRuntime)
                }
                return true
            }
            lock.lock()
            let deliver = !invalidated
            lock.unlock()
            reply(ready && deliver)
        }
    }

    func attachBoard(_ board: IOSurface) {
        guard DocumentLimits.boardWord(board) != nil else { return }
        lock.lock()
        if active == nil && !invalidated { self.board = board }
        lock.unlock()
    }

    func cancel(_ request: Int64) {
        lock.lock()
        guard active == request else { lock.unlock(); return }
        cancelled = true
        let requests = self.requests
        lock.unlock()
        cancelVisionRequests(requests)
    }

    private func perform<T>(request: Int64, main: Bool = false, subject: Bool = false, empty: T?, reply: @escaping (T?) -> Void, body: @escaping () -> T?) {
        lock.lock()
        var marker = board.flatMap(DocumentMarker.init)
        #if DEBUG
        if marker == nil { marker = testMarker }
        #endif
        guard sandboxed, !invalidated, active == nil, let marker else { lock.unlock(); reply(nil); return }
        active = request
        cancelled = false
        lock.unlock()
        let admission = subject ? Self.subjectAdmission : Self.admission
        let admitted = admission.submit(on: main ? DispatchQueue.main : subject ? Self.subjectQueue : Self.queue) { [self, marker] in
            lock.lock()
            let shouldRun = !cancelled && !invalidated
            lock.unlock()
            let result = shouldRun ? DocumentWatchdog.shared.guarded(marker: marker, lane: subject ? 1 : 0, body) : nil
            lock.lock()
            let deliver = !cancelled && !invalidated
            active = nil
            if !deliver, #available(macOS 10.15, *) { (runtimeStorage as? DocumentRecognitionRuntime)?.reset() }
            requests.removeAll()
            lock.unlock()
            admission.finish()
            reply(deliver && shouldRun ? (result ?? empty) : nil)
        }
        if !admitted {
            lock.lock()
            active = nil
            lock.unlock()
            reply(nil)
        }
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
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, page >= 0 else { reply(nil, nil); return }
        perform(request: request, reply: { reply($0, nil) }) {
            DocumentParser.renderNaturalReply(data: data, page: Int(page), includeText: includeText)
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
            let allowed = sandboxed && !invalidated
            let existing = receivedPDFBufferStorage
            lock.unlock()
            guard allowed else { reply(nil); return }
            if let existing { reply(existing.buffers); return }
            guard let first = DocumentReceivedPDFWire.makeBuffer(), let second = DocumentReceivedPDFWire.makeBuffer() else { reply(nil); return }
            let pool = DocumentReceivedPDFBufferPool([first, second])
            lock.lock()
            let deliver = !invalidated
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
            DocumentInlineMarkdownParser.parse(data: data, arriving: arriving, lockdown: lockdown).flatMap { DocumentWire.encode($0) }
        }
    }

    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumRichTextBytes, let format = DocumentTextFormat(rawValue: format) else { reply(nil); return }
        guard !format.isSanitized || data.count <= DocumentTextPolicy.maximumInputBytes else { reply(nil); return }
        perform(request: request, main: format.sourceFormat == .html, reply: reply) {
            if format == .preparedMarkdown {
                guard #available(macOS 12.0, *) else { return nil }
                return DocumentParser.importPreparedMarkdown(data: data).flatMap { DocumentWire.encode($0) }
            }
            if format == .inlineMarkdown || format == .streamingMarkdown || format == .outgoingMarkdown {
                return DocumentInlineMarkdownParser.parse(data: data, arriving: format == .streamingMarkdown, display: format != .outgoingMarkdown).flatMap { DocumentWire.encode($0) }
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
        guard #available(macOS 10.15, *), DocumentLimits.validSurface(surface), let mode = DocumentRecognitionMode(rawValue: mode) else { reply(nil); return }
        recognize(request: request, reportProgress: reportProgress, reply: reply) { progress, register in
            DocumentParser.recognitionReply(surface: surface, mode: mode, progress: progress, register: register, runtime: self.recognitionRuntime)
        }
    }

    func recognizePixels(_ pixels: NSData, offset: Int32, request: Int64, width: Int32, height: Int32, bytesPerRow: Int32, bgra: Bool, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        guard #available(macOS 10.15, *), DocumentRecognitionPixels.valid(pixels, offset: Int(offset), width: Int(width), height: Int(height), bytesPerRow: Int(bytesPerRow)), let mode = DocumentRecognitionMode(rawValue: mode) else { reply(nil); return }
        recognize(request: request, reportProgress: reportProgress, reply: reply) { progress, register in
            DocumentParser.recognitionReply(pixels: pixels, offset: Int(offset), width: Int(width), height: Int(height), bytesPerRow: Int(bytesPerRow), bgra: bgra, mode: mode, progress: progress, register: register, runtime: self.recognitionRuntime)
        }
    }

    func liftSubject(_ surface: IOSurface, request: Int64, colorSpace: Data, x: Double, y: Double, reply: @escaping (Data?, IOSurface?) -> Void) {
        guard #available(macOS 14.0, *), DocumentLimits.validSurface(surface), DocumentSubjectWire.validInput(width: surface.width, height: surface.height), let space = DocumentSubjectWire.decode(colorSpace) else { reply(nil, nil); return }
        #if DEBUG
        Self.testLiftReceived?()
        #endif
        lock.lock()
        let warming = warmupRequests
        lock.unlock()
        cancelVisionRequests(warming)
        let point: CGPoint? = x.isFinite && y.isFinite && x >= 0 && x <= 1 && y >= 0 && y <= 1 ? CGPoint(x: x, y: y) : nil
        perform(request: request, subject: true, empty: nil as (metadata: Data, surface: IOSurface?)?, reply: { reply($0?.metadata, $0?.surface) }) { [self] in
            DocumentSubjectLifting.reply(surface: surface, colorSpace: space, point: point, register: { [weak self] requests in self?.register(requests) })
        }
    }

    private func registerWarmup(_ requests: [VNRequest]) {
        lock.lock()
        warmupRequests = requests
        let cancel = invalidated
        lock.unlock()
        if cancel { cancelVisionRequests(requests) }
    }

    private func register(_ requests: [VNRequest]) {
        lock.lock()
        self.requests = requests
        let cancel = cancelled || invalidated
        lock.unlock()
        if cancel { cancelVisionRequests(requests) }
    }

    @available(macOS 10.15, *)
    private func recognize(request: Int64, reportProgress: Bool, reply: @escaping (Data?) -> Void, body: @escaping (((Double) -> Void)?, @escaping ([VNRequest]) -> Void) -> Data?) {
        recognize(request: request, reply: reply) { [self] in
            let transport = reportProgress ? DocumentRecognitionProgress { [weak self] fraction in
                guard let self else { return }
                self.lock.lock()
                let deliver = !self.cancelled && !self.invalidated && self.active == request
                self.lock.unlock()
                if deliver { (self.connection?.remoteObjectProxy as? DocumentProgressXPC)?.progress(request, fraction: fraction) }
            } : nil
            let progress: ((Double) -> Void)? = transport.map { transport in { fraction in transport.update(fraction) } }
            return body(progress, { [weak self] requests in
                guard let self else { return }
                self.lock.lock()
                self.requests = requests
                let cancel = self.cancelled || self.invalidated
                self.lock.unlock()
                if cancel { cancelVisionRequests(requests) }
            })
        }
    }

    func recognize(request: Int64, reply: @escaping (Data?) -> Void, body: @escaping () -> Data?) {
        perform(request: request, empty: nil, reply: reply, body: body)
    }
}

enum DocumentSandbox {
    static let isSandboxed: Bool = {
        guard let task = SecTaskCreateFromSelf(nil), let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil), (value as? Bool) == true,
              ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil,
              let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else { return false }
        if let directory = opendir(home) { closedir(directory); return false }
        return true
    }()
}

private func cancelVisionRequests(_ requests: [VNRequest]) {
    if #available(macOS 10.15, *) {
        requests.forEach { $0.cancel() }
    }
}
