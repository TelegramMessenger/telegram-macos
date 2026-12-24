import DocumentMessages
import DocumentRecords
import Foundation
import PlatformRasterMac
import PlatformServices

public typealias DocumentRecognitionImage = CGImage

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

final class DocumentBudget {
    private let lock = NSLock()
    private let maximumCount: Int
    private let maximumBytes: Int
    private var used = (count: 0, bytes: 0)

    init(count: Int, bytes: Int) {
        maximumCount = count
        maximumBytes = bytes
    }

    var usage: (count: Int, bytes: Int) { lock.withLock { used } }

    func reserve(_ bytes: Int) -> Bool {
        lock.withLock {
            guard used.count < maximumCount, bytes <= maximumBytes - used.bytes else { return false }
            used = (used.count + 1, used.bytes + bytes)
            return true
        }
    }

    func release(_ bytes: Int) { lock.withLock { used = (used.count - 1, used.bytes - bytes) } }
}

public final class DocumentClient {
    private static let logLock = NSLock()
    private static var logSink: ((String) -> Void)?
    public static var log: ((String) -> Void)? {
        get { logLock.withLock { logSink } }
        set { logLock.withLock { logSink = newValue } }
    }

    public static let shared = bundled("pdf", parts: .pdf, document: .document, recognition: .documentRecognition)
    public static let fast = bundled("fast", parts: [.text, .contact], document: .documentFast)

    private static func bundled(_ name: String, parts: DocumentWarmupParts, document: IsolatedHelper, recognition: IsolatedHelper? = nil) -> DocumentClient {
        DocumentMemoryPressure.install()
        return DocumentClient(name: name, poisonFile: DocumentFailurePolicy.defaultFile, parts: parts, lossBudget: .process,
                              recognition: recognition.map { helper in { Platform.current.isolatedService(helper) } }) { Platform.current.isolatedService(document) }
    }

    private enum Reply<Value> {
        case value(Value), nothing, malformed
    }

    private final class Worker {
        let queue: DispatchQueue
        let service: () -> IsolatedService
        let warmth: DocumentWarmth
        let pixels = DispatchSemaphore(value: 1)

        init(_ name: String, parts: DocumentWarmupParts, budget: DocumentLossBudget, service: @escaping () -> IsolatedService) {
            queue = DispatchQueue(label: "org.telegram.Document." + name, qos: .userInitiated, autoreleaseFrequency: .workItem)
            self.service = service
            warmth = DocumentWarmth(service: service, parts: parts, budget: budget) { DocumentClient.log?("DocumentClient[\(name)] " + $0) }
        }
    }

    private let name: String
    let callbacks = DispatchQueue(label: "org.telegram.Document.callbacks", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let poison: DocumentPoison
    private let document: Worker
    private let recognition: Worker
    private let subject: Worker
    private let raster: DocumentInputRaster
    let requests = DocumentBudget(count: DocumentLimits.maximumQueued, bytes: DocumentLimits.maximumPendingBytes)
    let messages = DocumentBudget(count: DocumentLimits.maximumQueuedMessages, bytes: DocumentLimits.maximumPendingMessageBytes)
    let contactCache = DocumentContactCache()
    let contactRequests = DocumentContactRequests()
    let contactPrefetcher = DocumentContactPrefetcher()

    public convenience init(poisonFile: URL? = nil, recognition: (() -> IsolatedService)? = nil, document: @escaping () -> IsolatedService) {
        self.init(name: "document", poisonFile: poisonFile, parts: [.pdf, .text], lossBudget: DocumentLossBudget(), recognition: recognition, document: document)
    }

    init(name: String, poisonFile: URL?, parts: DocumentWarmupParts, lossBudget: DocumentLossBudget, recognition: (() -> IsolatedService)?,
         raster: DocumentInputRaster = DocumentInputRaster(), document: @escaping () -> IsolatedService) {
        self.name = name
        self.raster = raster
        poison = DocumentPoison(file: poisonFile)
        self.document = Worker(name, parts: parts, budget: lossBudget, service: document)
        self.recognition = Worker("recognition", parts: .vision, budget: lossBudget, service: recognition ?? document)
        subject = Worker("subject", parts: .subject, budget: DocumentLossBudget(), service: recognition ?? document)
    }

    var warmths: [DocumentWarmth] { [document, recognition, subject].map(\.warmth) }

    public func prewarm(completion: ((Bool) -> Void)? = nil) { document.warmth.prepare(completion: completion) }
    public func prewarmRecognition(completion: ((Bool) -> Void)? = nil) { recognition.warmth.prepare(completion: completion) }
    public func prewarmSubjectLifting(completion: ((Bool) -> Void)? = nil) { subject.warmth.prepare(completion: completion) }
    public func keepWarm(prewarm: Bool = true) -> DocumentCancellation { document.warmth.hold(prewarm: prewarm) }
    func trimForMemoryPressure() { [document, recognition].forEach { $0.service().endIfIdle() } }

    @discardableResult
    public func renderReceivedPDFPreview(data: Data, completion: @escaping (DocumentPDFPage?) -> Void) -> DocumentCancellation {
        guard DocumentReceivedMedia.requiresPDFService(data, isLocal: false) else { return deliver(nil, to: completion) }
        return submit(.receivedPDF, data: data, to: document, decode: { reply in
            guard let (metadata, surface) = DocumentReply.picture(reply) else { return .malformed }
            return DocumentReceivedPDFWire.decode(metadata: metadata, surface: surface).map(Reply.value) ?? .nothing
        }, completion: completion)
    }

    @discardableResult
    public func renderPDFNatural(data: Data, page: Int = 0, includeText: Bool = true, completion: @escaping (DocumentPDFPage?) -> Void) -> DocumentCancellation {
        submit(.naturalPDF(page: page, includeText: includeText), data: data, to: document, decode: { reply in
            guard let result = reply.copyBulk().flatMap(DocumentNaturalWire.decode), page < result.pageCount else { return .malformed }
            return .value(result)
        }, completion: completion)
    }

    @discardableResult
    public func importSanitizedText(data: Data, format: DocumentTextFormat, completion: @escaping (DocumentAttributedText?) -> Void) -> DocumentCancellation {
        guard let format = [.rtf: .sanitizedRTF, .rtfd: .sanitizedRTFD, .html: .sanitizedHTML][format.sourceFormat] as DocumentTextFormat? else { return deliver(nil, to: completion) }
        return submit(.text(format, nil), data: data, to: document, decode: { reply in
            guard let reply = reply.copyBulk(), case let .text(value)? = DocumentImportReply(reply, answering: .text(data, format)) else { return .malformed }
            return .value(value)
        }, completion: completion)
    }

    @discardableResult
    public func importInlineMarkdown(data: Data, arriving: Bool = false, display: Bool = true, lockdown: DocumentMarkdownLockdown? = nil, completion: @escaping (DocumentInlineMarkdown?) -> Void) -> DocumentCancellation {
        let format: DocumentTextFormat = display ? (arriving ? .streamingMarkdown : .inlineMarkdown) : .outgoingMarkdown
        return submit(.text(format, lockdown), data: data, to: document, within: messages, decode: { reply in
            guard let reply = reply.copyBulk(), case let .inlineMarkdown(value)? = DocumentImportReply(reply, answering: .text(data, format, lockdown)) else { return .malformed }
            return .value(value)
        }, completion: completion)
    }

    @available(macOS 12.0, *)
    @discardableResult
    public func importPreparedMarkdown(data: Data, completion: @escaping (DocumentPreparedMarkdown?) -> Void) -> DocumentCancellation {
        submit(.text(.preparedMarkdown, nil), data: data, to: document, decode: { reply in
            guard let value = DocumentWire.decode(DocumentPreparedMarkdown.self, data: reply.copyBulk()), value.isValid else { return .malformed }
            return .value(value)
        }, completion: completion)
    }

    @discardableResult
    public func recognize(image: CGImage, mode: DocumentRecognitionMode, progress: ((Double) -> Void)? = nil, completion: @escaping ([DocumentRecognition]?) -> Void) -> DocumentCancellation {
        submit(.recognize(mode, reportsProgress: progress != nil), image: image, to: recognition, progress: progress, decode: { reply in
            reply.copyBulk().flatMap(DocumentRecordWire.decodeRecognitions).map(Reply.value) ?? .malformed
        }, completion: completion)
    }

    @discardableResult
    public func liftSubject(image: CGImage, point: CGPoint?, completion: @escaping (DocumentLiftedSubject?) -> Void) -> DocumentCancellation {
        guard DocumentSubjectWire.validInput(width: image.width, height: image.height), let transport = DocumentSubjectWire.transport(image.colorSpace) else { return deliver(nil, to: completion) }
        subject.warmth.yield()
        return submit(.liftSubject(point.flatMap(DocumentSubjectWire.validPoint)), data: transport.data, image: image, space: transport.space, to: subject, decode: { reply in
            guard !reply.data.isEmpty else { return .nothing }
            guard let (metadata, surface) = DocumentReply.picture(reply), let result = DocumentSubjectWire.lifted(metadata, layout: DocumentLimits.surfaceLayout(surface), image: { DocumentLimits.image(surface, colorSpace: $0) }) else { return .malformed }
            return .value(result)
        }, completion: completion)
    }

    @discardableResult
    func parseNative<Value>(data: Data, kind: DocumentNativeKind, decode: @escaping (Data) -> Value?, completion: @escaping (Value?) -> Void) -> DocumentCancellation {
        submit(.native(kind), data: data, to: document, decode: { reply in
            reply.copyBulk().flatMap(decode).map(Reply.value) ?? .malformed
        }, completion: completion)
    }

    func deliver<Value>(_ value: Value?, to completion: @escaping (Value?) -> Void) -> DocumentCancellation {
        let cancellation = DocumentCancellation()
        callbacks.async { if !cancellation.isCancelled { completion(value) } }
        return cancellation
    }

    private func submit<Value>(_ kind: DocumentRequest.Kind, data: Data = Data(), image: CGImage? = nil, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), to worker: Worker, within budget: DocumentBudget? = nil,
                               progress: ((Double) -> Void)? = nil, decode: @escaping (IsolatedMessage) -> Reply<Value>, completion: @escaping (Value?) -> Void) -> DocumentCancellation {
        guard kind.accepts(bytes: data.count, image: image.map { ($0.width, $0.height) }) else { return deliver(nil, to: completion) }
        let input = image.flatMap { DocumentInputImage($0, space: space) }
        guard image == nil || input != nil else { return deliver(nil, to: completion) }
        let budget = budget ?? requests, cost = data.count + (input?.plan.reservedBytes ?? 0)
        guard budget.reserve(cost) else { return deliver(nil, to: completion) }
        let cancellation = DocumentCancellation(), poison = self.poison, name = self.name
        let finish: (Value?) -> Void = { value in
            budget.release(cost)
            if !cancellation.isCancelled { completion(value) }
        }
        worker.queue.async { [callbacks, raster] in
            let identity = { kind.identity(data, image: image) }
            if image != nil { worker.pixels.wait() }
            let abandon = {
                if image != nil { worker.pixels.signal() }
                callbacks.async { finish(nil) }
            }
            guard !cancellation.isCancelled, !poison.denies(identity) else { return abandon() }
            let request: DocumentRequest?
            if let input {
                request = raster.request(kind, data: data, input: input, cancellation: cancellation)
            } else {
                request = DocumentRequest(kind, data: data)
            }
            guard let message = request?.message else { return abandon() }
            let operation = kind.operation
            let handle = worker.service().submit(operation.id, message: message, timeout: .infinity, priority: .user, progress: progress.map { progress in
                { if !cancellation.isCancelled { progress($0) } }
            }) { result in
                if image != nil { worker.pixels.signal() }
                var value: Value?
                switch result {
                case let .success(reply):
                    worker.warmth.succeeded()
                    switch decode(reply) {
                    case let .value(decoded): value = decoded
                    case .nothing: break
                    case .malformed: (identity()?.request).map(poison.record)
                    }
                case .failure(.cancelled): break
                case let .failure(error):
                    let blamed = error.blames(identity)
                    blamed.map(poison.record)
                    DocumentClient.log?("DocumentClient[\(name)] lost \(operation): \(error) poisoned=\(blamed != nil)")
                }
                finish(value)
            }
            cancellation.install { kind.stopsWhenCancelled ? handle.cancel() : handle.cancelIfWaiting() }
        }
        return cancellation
    }
}

struct DocumentInputImage {
    let image: CGImage
    let space: CGColorSpace
    let plan: DocumentInputPlan

    init?(_ image: CGImage, space: CGColorSpace) {
        guard let pixels = DocumentPixelLayout(image) else { return nil }
        let alpha: DocumentInputPlan.Alpha
        switch image.alphaInfo {
        case .premultipliedFirst: alpha = .premultipliedFirst
        case .noneSkipFirst: alpha = .skipFirst
        default: alpha = .other
        }
        self.image = image
        self.space = space
        plan = DocumentInputPlan(pixels: pixels, littleEndian32: image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little, alpha: alpha)
    }
}

extension DocumentPixelLayout {
    init?(_ image: DocumentRecognitionImage) {
        guard DocumentLimits.validDimensions(width: image.width, height: image.height) else { return nil }
        self.init(width: image.width, height: image.height, bytesPerRow: DocumentLimits.alignedRow(width: image.width), pageSize: NSPageSize())
    }
}

private extension DocumentRequest.Kind {
    var stopsWhenCancelled: Bool {
        switch self {
        case .recognize, .liftSubject: return true
        case .warmUp, .receivedPDF, .naturalPDF, .text, .native: return false
        }
    }
}

private extension IsolatedServiceError {
    func blames(_ identity: () -> DocumentIdentity?) -> Data? {
        switch self {
        case .crashed, .timeLimitExceeded: return identity()?.source
        case .invalidReply, .rejected(.malformedInput): return identity()?.request
        default: return nil
        }
    }
}

enum DocumentMemoryPressure {
    private static let observation = Platform.current.memoryPressure.observe(on: .global(qos: .utility)) { _ in
        DocumentClient.shared.trimForMemoryPressure()
        DocumentClient.fast.trimForMemoryPressure()
    }

    static func install() { _ = observation }
}
