import Foundation
import PlatformServices
import TelegramRust

public enum ModelPreviewRemoteError: Error, Equatable {
    case unavailable, unreadable, connection, timeout, invalidPayload, busy, quarantined, cancelled
    case service(IsolatedFailureCode)
}

public final class ModelPreviewRemote {
    public typealias Consumer = (_ result: Result<Data, ModelPreviewRemoteError>, _ release: @escaping () -> Void) -> Void

    public static let shared = ModelPreviewRemote()
    package static let maximumRequests = 8
    public static let clientTimeout: TimeInterval = 30

    private struct Import {
        let file: FileHandle
        let request: ModelPreviewRequest
        let ticket: Ticket
        let deadline: DispatchTime?
        let consume: Consumer
        var channel: IsolatedChannel?
        var hasArrived = false

        func finish(_ result: Result<Data, ModelPreviewRemoteError>) { consume(result, ticket.finish) }
    }

    private let isEmbedded: Bool?
    private let service: () -> IsolatedService
    private let channels: IsolatedChannels
    private let executionTime: TimeInterval
    private let queue = DispatchQueue(label: "org.telegram.modelpreview.remote", qos: .userInitiated)
    private let admission: UInt64
    private let failurePolicy: ModelPreviewFailurePolicy
    private var failures: [UInt8] = []
    private let lock = NSLock()
    private var pending: [UUID: Import] = [:]

    public convenience init() {
        self.init(isEmbedded: Self.isEmbedded(), service: { Platform.current.isolatedService(ModelPreviewRequest.helper) })
    }

    init(isEmbedded: Bool? = true, failurePolicy: ModelPreviewFailurePolicy = ModelPreviewFailurePolicy(), executionTime: TimeInterval = 20, replyBudget: Int = 256 << 20,
         service: @escaping () -> IsolatedService) {
        self.isEmbedded = isEmbedded
        self.failurePolicy = failurePolicy
        self.executionTime = executionTime
        self.service = service
        channels = IsolatedChannels(limits: ModelPreviewRequest.messages, service: service)
        var limits: [UInt8] = [51]
        limits.append(littleEndian: UInt64(Self.maximumRequests))
        limits.append(littleEndian: UInt64(replyBudget))
        admission = telegram_helper_rules(0, limits, limits.count).object ?? 0
    }

    deinit { _ = loom_bridge_free(admission) }

    package func take() -> Ticket? {
        ModelPreviewRules.ask(52, on: admission).map { Ticket(self, ModelPreviewRules.number($0)) }
    }

    package final class Ticket {
        private let remote: ModelPreviewRemote
        let number: UInt64
        var admission: UInt64 { remote.admission }

        fileprivate init(_ remote: ModelPreviewRemote, _ number: Int) {
            self.remote = remote
            self.number = UInt64(number)
        }

        package func reserve(_ count: Int) -> Bool {
            ModelPreviewRules.ask(53, words: [number, UInt64(max(0, count))], on: admission) == [1]
        }

        package func finish() {
            _ = ModelPreviewRules.ask(54, words: [number], on: admission)
        }

        deinit { finish() }
    }

    public var isAvailable: Bool { isEmbedded ?? (Platform.current.modelPreview != nil && service().isInstalled) }

    static func isEmbedded(in bundle: Bundle = .main) -> Bool? {
        #if os(macOS)
        guard #available(macOS 15, *) else { return false }
        return Bundle(url: bundle.bundleURL.appendingPathComponent("Contents/XPCServices/\(ModelPreviewRequest.helper.name).xpc", isDirectory: true))?.bundleIdentifier != nil
        #else
        return nil
        #endif
    }

    @discardableResult
    public func importModel(path: String, fileExtension: String, completion: @escaping (Result<Data, ModelPreviewRemoteError>) -> Void) -> UUID {
        importModel(path: path, fileExtension: fileExtension) { result, release in
            defer { release() }
            completion(result)
        }
    }

    @discardableResult
    public func importModel(path: String, fileExtension: String, trust: ModelPreviewTrust = .standard, deadline: DispatchTime? = nil,
                            consume: @escaping Consumer) -> UUID {
        let id = UUID(), format = fileExtension.lowercased(), files = Platform.current.regularFiles, maximum = trust.limits.maxFileSize
        func refuse(_ error: ModelPreviewRemoteError) -> UUID {
            consume(.failure(error), {})
            return id
        }
        guard isEmbedded != false else { return refuse(.unavailable) }
        guard trust.allows(format) else { return refuse(.unreadable) }
        guard let ticket = take() else { return refuse(.busy) }
        guard let file = files.openReadOnly(path, maximumBytes: maximum, followLinks: true), let size = files.readOnlySize(file, maximumBytes: maximum),
              let request = ModelPreviewRequest(trust: trust, format: format, count: Int(size)) else { return refuse(.unreadable) }
        lock.withLock { pending[id] = Import(file: file, request: request, ticket: ticket, deadline: deadline, consume: consume) }
        queue.async { [self] in run(id) }
        if let deadline { DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: deadline) { [weak self] in self?.withdraw(id)?.finish(.failure(.timeout)) } }
        return id
    }

    public func cancel(_ id: UUID) {
        guard let waiting = withdraw(id, unlessArrived: true) else { return }
        waiting.channel?.close()
        DispatchQueue.global(qos: .userInitiated).async { waiting.finish(.failure(.cancelled)) }
    }

    private func withdraw(_ id: UUID, unlessArrived: Bool = false) -> Import? {
        lock.withLock { unlessArrived && pending[id]?.hasArrived == true ? nil : pending.removeValue(forKey: id) }
    }

    private func run(_ id: UUID) {
        guard let next = lock.withLock({ pending[id] }) else { return }
        var result = Result<Data, ModelPreviewRemoteError>.failure(.quarantined), blamesInput = false
        if next.deadline.map({ $0 <= .now() }) == true {
            result = .failure(.timeout)
        } else if !failurePolicy.contains(next.file, format: next.request.format) {
            if window(0) == [1] { (result, blamesInput) = load(next, id) } else { result = .failure(.busy) }
        }
        guard withdraw(id) != nil else { return }
        if blamesInput {
            failurePolicy.record(next.file, format: next.request.format)
            failures = window(1) ?? failures
        }
        next.finish(result)
    }

    private func window(_ record: UInt8) -> [UInt8]? {
        var input = [record]
        input.append(littleEndian: ProcessInfo.processInfo.systemUptime.bitPattern)
        return ModelPreviewRules.ask(55, input + failures)
    }

    private func load(_ model: Import, _ id: UUID) -> (Result<Data, ModelPreviewRemoteError>, blamesInput: Bool) {
        let channel = channels.open(ModelPreviewRequest.open, model.request.encoded, onMessage: { _ in }, onEnd: {})
        defer { channel.close() }
        let calls = PageCalls(channel)
        do {
            try update(id) { $0.channel = channel }
            try upload(model, calls, until: .now() + executionTime)
            try update(id) { $0.hasArrived = true }
            calls.hasModel = true
            return (.success(try download(model, calls, until: .now() + executionTime)), false)
        } catch {
            let error = error as? ModelPreviewRemoteError ?? .connection
            if error == .timeout || error == .invalidPayload { channels.giveUpHelper(of: channel) }
            return (.failure(error), ModelPreviewRules.ask(56, [error == .invalidPayload ? 0 : error == .timeout ? 1 : error == .connection ? 2 : 3, calls.hasModel ? 1 : 0]) == [1])
        }
    }

    private func upload(_ model: Import, _ calls: PageCalls, until limit: DispatchTime) throws {
        let count = model.request.count
        var buffer = [UInt8](repeating: 0, count: min(ModelPreviewPages.size, count))
        func acknowledge() throws { guard try calls.answer(until: limit).isEmpty else { throw ModelPreviewRemoteError.invalidPayload } }
        var offset = 0, done = 0
        while let part = ModelPreviewPages.next(at: offset, done: done, of: count) {
            guard Platform.current.regularFiles.readChunk(model.file, at: Int64(offset), count: part.length, into: &buffer) == part.length else { throw ModelPreviewRemoteError.unreadable }
            if !part.mayGo {
                try acknowledge()
                done += ModelPreviewPages.size
            }
            calls.ask(ModelPreviewRequest.upload, ModelPreviewPages.page(Data(buffer.prefix(part.length)), at: offset, of: count))
            offset += part.length
        }
        while calls.waiting > 0 { try acknowledge() }
    }

    private func update(_ id: UUID, _ change: (inout Import) -> Void) throws {
        try lock.withLock {
            guard var model = pending[id] else { throw ModelPreviewRemoteError.cancelled }
            change(&model)
            pending[id] = model
        }
    }

    private func download(_ model: Import, _ calls: PageCalls, until limit: DispatchTime) throws -> Data {
        var pages = ModelPreviewPages(maximum: model.request.maximumReplyBytes, ticket: model.ticket), asked = 0
        while true {
            while ModelPreviewPages.next(at: asked, done: pages.received, of: pages.total)?.mayGo == true {
                calls.ask(ModelPreviewRequest.download, IsolatedWriter.write { $0.put(UInt32(asked)) })
                asked += ModelPreviewPages.size
            }
            guard pages.append(try calls.answer(until: limit)) else { throw pages.isOverBudget ? ModelPreviewRemoteError.busy : .invalidPayload }
            if let complete = pages.complete { return complete }
        }
    }
}

private final class PageCalls {
    private let channel: IsolatedChannel
    private let arrival = DispatchSemaphore(value: 0), lock = NSLock()
    private var answers: [Data?] = []
    private(set) var waiting = 0
    var hasModel = false

    init(_ channel: IsolatedChannel) { self.channel = channel }

    func ask(_ kind: UInt16, _ body: Data) {
        waiting += 1
        channel.call(kind, body) { [self] answer in
            lock.withLock { answers.append(answer) }
            arrival.signal()
        }
    }

    func answer(until limit: DispatchTime) throws -> Data {
        guard arrival.wait(timeout: limit) == .success else { throw ModelPreviewRemoteError.timeout }
        waiting -= 1
        guard let answer = lock.withLock({ answers.removeFirst() }) else {
            throw channel.hasLostService ? ModelPreviewRemoteError.connection : .service(.malformedInput)
        }
        return answer
    }
}
