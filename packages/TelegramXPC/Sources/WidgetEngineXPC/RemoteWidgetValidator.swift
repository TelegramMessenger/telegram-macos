import Foundation
import LoomCore
import QuartzCore
import WidgetSandbox
import WidgetSandboxProtocol

final class RemoteWidgetValidator: WidgetValidator {
    static let serviceEnded = "the widget engine process ended"
    var onDiag: (String, String) -> Void
    let recyclable: Bool
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<Void>()
    private let connection: NSXPCConnection
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var deathReason: String?
    private var cpuSink: ((Double) -> Void)?
    private var lastNodes = 0
    private var lastStopped: String?
    private var strict = false

    private(set) var roundTrips = 0
    private(set) var roundTripSeconds: Double = 0

    convenience init(serviceName: String, theme: String, shared: Bool, timeout: TimeInterval = WidgetValidatorXPCInterface.callTimeout, onDiag: @escaping (String, String) -> Void) {
        self.init(connection: NSXPCConnection(serviceName: serviceName), theme: theme, shared: shared, timeout: timeout, onDiag: onDiag)
    }

    convenience init(endpoint: NSXPCListenerEndpoint, theme: String, shared: Bool, timeout: TimeInterval = WidgetValidatorXPCInterface.callTimeout, onDiag: @escaping (String, String) -> Void) {
        self.init(connection: NSXPCConnection(listenerEndpoint: endpoint), theme: theme, shared: shared, timeout: timeout, onDiag: onDiag)
    }

    private init(connection: NSXPCConnection, theme: String, shared: Bool, timeout: TimeInterval, onDiag: @escaping (String, String) -> Void) {
        self.onDiag = onDiag
        self.recyclable = shared
        self.timeout = timeout
        self.connection = connection
        self.queue = DispatchQueue(label: "widget.validator.remote", qos: .userInitiated)
        queue.setSpecific(key: queueKey, value: ())
        connection.remoteObjectInterface = WidgetValidatorXPCInterface.service()
        connection.interruptionHandler = { [weak self] in
            self?.die(RemoteWidgetValidator.serviceEnded)
        }
        connection.invalidationHandler = { [weak self] in
            self?.die(RemoteWidgetValidator.serviceEnded)
        }
        connection.resume()
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            self?.die("the widget validator did not open: \(error.localizedDescription)")
        } as? WidgetValidatorServiceXPC
        proxy?.validatorOpen(theme: theme, shared: shared, icons: false) { [weak self] error in
            if let error {
                self?.die(String(error.prefix(WidgetValidatorXPCInterface.maxDiagnosticBytes)))
            }
        }
    }

    deinit {
        connection.invalidate()
    }

    var isAlive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return deathReason == nil
    }

    private func die(_ reason: String) {
        lock.lock()
        let first = deathReason == nil
        if first {
            deathReason = reason
        }
        lock.unlock()
        if first {
            connection.invalidate()
        }
    }

    private var dead: String? {
        lock.lock()
        defer { lock.unlock() }
        return deathReason
    }

    func perform(_ block: @escaping () -> Void) {
        queue.async(execute: block)
    }

    private func send(_ request: WidgetValidatorRequest) {
        guard dead == nil else {
            return
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            self?.die("the widget validator failed: \(error.localizedDescription)")
        } as? WidgetValidatorServiceXPC
        proxy?.validatorSend(WidgetValidatorXPCInterface.encode(request))
    }

    final class Answer {
        private let lock = NSLock()
        private var settled = false
        private var data: Data?
        private var failure: String?
        private var lost = false

        func resolve(data: Data) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !settled else { return false }
            settled = true
            self.data = data
            return true
        }

        func fail(error: Error) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !settled else { return false }
            settled = true
            let code = (error as NSError).code
            self.lost = code == NSXPCConnectionInterrupted || code == NSXPCConnectionInvalid
            self.failure = error.localizedDescription
            return true
        }

        func result() -> (data: Data?, failure: String?, lost: Bool) {
            lock.lock()
            defer { lock.unlock() }
            return (data, failure, lost)
        }
    }

    private func call(_ request: WidgetValidatorRequest) -> WidgetValidatorReply? {
        guard dead == nil else {
            return nil
        }
        if Thread.isMainThread {
            die("the widget validator was called on the main thread")
            return nil
        }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            if answer.fail(error: error) {
                done.signal()
            }
        } as? WidgetValidatorServiceXPC
        guard let proxy else {
            die("the widget validator has no proxy")
            return nil
        }
        let started = CACurrentMediaTime()
        proxy.validatorCall(WidgetValidatorXPCInterface.encode(request)) { data in
            if answer.resolve(data: data) {
                done.signal()
            }
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            die("the widget validator did not answer in \(Int(timeout)) s")
            return nil
        }
        let elapsedMs = (CACurrentMediaTime() - started) * 1000
        lock.lock()
        roundTrips += 1
        roundTripSeconds += elapsedMs / 1000
        lock.unlock()
        let outcome = answer.result()
        if let failure = outcome.failure {
            die(outcome.lost ? Self.serviceEnded : "the widget validator failed: \(failure)")
            return nil
        }
        guard let data = outcome.data, let reply = WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: data, max: WidgetValidatorXPCInterface.maxReplyBytes) else {
            die("the widget validator sent an unreadable answer")
            return nil
        }
        for diagnostic in reply.diagnostics.prefix(WidgetValidatorXPCInterface.maxDiagnostics) where diagnostic.count == 2 {
            onDiag(String(diagnostic[0].prefix(64)), String(diagnostic[1].prefix(WidgetValidatorXPCInterface.maxDiagnosticBytes)))
        }
        lastNodes = Self.clampedNodes(reply.nodes)
        lastStopped = reply.stopped.map { String($0.prefix(WidgetValidatorXPCInterface.maxDiagnosticBytes)) }
        if let ms = Self.clampedCpuMs(reply.cpuMs, elapsedMs: elapsedMs) {
            cpuSink?(ms)
        }
        return reply
    }

    func setAssetResolver(_ resolver: WidgetAssetResolver?) {
        let wanted = resolver != nil
        queue.async { [self] in send(WidgetValidatorRequest(call: .icons, flag: wanted)) }
    }

    func setPolicy(_ policy: SandboxPolicy) {
        queue.async { [self] in
            strict = policy == .strict
            send(WidgetValidatorRequest(call: .policy, text: policy.rawValue))
        }
    }

    func setNativeScrolling(_ enabled: Bool) {
        queue.async { [self] in send(WidgetValidatorRequest(call: .nativeScrolling, flag: enabled)) }
    }

    func useNativeModel(_ on: Bool) {
        queue.async { [self] in send(WidgetValidatorRequest(call: .nativeModel, flag: on)) }
    }

    func setCpuSink(_ sink: ((Double) -> Void)?) {
        queue.async { [self] in cpuSink = sink }
    }

    func warmStylesheets(_ texts: [String]) {
        guard !texts.isEmpty else {
            return
        }
        send(WidgetValidatorRequest(call: .warm, texts: texts))
    }

    func reset(theme: String) {
        guard DispatchQueue.getSpecific(key: queueKey) != nil else {
            return queue.async { [self] in reset(theme: theme) }
        }
        cpuSink = nil
        lastNodes = 0
        lastStopped = nil
        strict = false
        _ = call(WidgetValidatorRequest(call: .reset, text: theme))
    }

    func setTheme(_ theme: String) -> String {
        guard let text = call(WidgetValidatorRequest(call: .setTheme, text: theme))?.text else {
            return "[]"
        }
        return checked(text, Self.opsArray) ?? "[]"
    }

    private func checked(_ text: String, _ rule: (String) -> Bool) -> String? {
        guard rule(text) else {
            violation("the widget validator sent an answer of the wrong shape")
            return nil
        }
        return text
    }

    private func violation(_ reason: String) {
        onDiag("protocol-violation", reason)
        die(reason)
    }

    private func batch(_ reply: WidgetValidatorReply?, canvas: [Int: WidgetCanvasBatch], placeholders: [(id: Int, key: Int)]?, typed: Bool) -> TrustedValidator.RenderBatch {
        guard let reply else {
            return .empty
        }
        switch Self.renderBatch(reply, canvas: canvas, placeholders: placeholders, typed: typed, strict: strict) {
        case .success(let batch):
            return batch
        case .failure(let failure):
            violation(failure.reason)
            return .empty
        }
    }

    private func onQueue<T>(_ body: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil || Thread.isMainThread {
            return body()
        }
        return queue.sync(execute: body)
    }

    func processOpsForRenderer(_ json: String, canvas: [Int: WidgetCanvasBatch], typed: Bool) -> TrustedValidator.RenderBatch {
        return onQueue { processOpsOnQueue(json, canvas: canvas, typed: typed) }
    }

    private func processOpsOnQueue(_ json: String, canvas: [Int: WidgetCanvasBatch], typed: Bool) -> TrustedValidator.RenderBatch {
        let canvasData = canvas.isEmpty ? nil : SandboxRemoteCoding.encode(canvas: canvas)
        let request = WidgetValidatorRequest(call: .ops, text: json, flag: typed, canvas: canvasData)
        let reply = call(request)
        guard RemoteWidgetValidator.replyFits(reply, requestBytes: json.utf8.count + (canvasData?.count ?? 0)) else {
            violation("the widget validator answered with more than its request allows")
            return .empty
        }
        return batch(reply, canvas: canvas, placeholders: reply?.canvasIds == nil ? nil : WidgetCanvasReplies.placeholders(json), typed: typed)
    }

    func processBinary(_ payload: BinaryOpsPayload, canvas: [Int: WidgetCanvasBatch], typed: Bool) -> TrustedValidator.RenderBatch {
        return onQueue { processBinaryOnQueue(payload, canvas: canvas, typed: typed) }
    }

    private func processBinaryOnQueue(_ payload: BinaryOpsPayload, canvas: [Int: WidgetCanvasBatch], typed: Bool) -> TrustedValidator.RenderBatch {
        let encoded = SandboxRemoteCoding.encode(binary: payload)
        let canvasData = canvas.isEmpty ? nil : SandboxRemoteCoding.encode(canvas: canvas)
        let request = WidgetValidatorRequest(call: .binary, flag: typed, words: encoded.words, strings: encoded.strings, canvas: canvasData)
        let reply = call(request)
        guard RemoteWidgetValidator.replyFits(reply, requestBytes: encoded.words.count + encoded.strings.count + (canvasData?.count ?? 0)) else {
            violation("the widget validator answered with more than its request allows")
            return .empty
        }
        return batch(reply, canvas: canvas, placeholders: nil, typed: typed)
    }

    static let replyGrowth = 4
    static let replySlack = (2 << 20) + (64 << 10)

    static func replyFits(_ reply: WidgetValidatorReply?, requestBytes: Int) -> Bool {
        guard let text = reply?.text else {
            return true
        }
        return text.utf8.count <= requestBytes * replyGrowth + replySlack
    }

    var nodeCount: Int {
        return lastNodes
    }

    var stopped: String? {
        return dead ?? lastStopped
    }

    func validateQuery(_ json: String) -> String? {
        guard let text = call(WidgetValidatorRequest(call: .query, text: json))?.text, !text.isEmpty else {
            return nil
        }
        return checked(text, Self.object)
    }

    func validateQueryForRenderer(_ json: String) -> String? {
        guard let text = call(WidgetValidatorRequest(call: .queryForRenderer, text: json))?.text else { return nil }
        return checked(text, Self.object)
    }

    func rewriteMediaQuery(_ query: String) -> String {
        return call(WidgetValidatorRequest(call: .rewriteMediaQuery, text: query))?.text ?? ""
    }

    func validateListen(_ json: String) -> String {
        guard let text = call(WidgetValidatorRequest(call: .listen, text: json))?.text else {
            return "[]"
        }
        return checked(text, Self.stringArray) ?? "[]"
    }

    func validatePreventDefault(_ json: String) -> String {
        guard let text = call(WidgetValidatorRequest(call: .preventDefault, text: json))?.text else {
            return "[]"
        }
        return checked(text, Self.stringArray) ?? "[]"
    }

    func validateAnim(_ json: String) -> String {
        guard let text = call(WidgetValidatorRequest(call: .anim, text: json))?.text else {
            return "[]"
        }
        return checked(text, Self.opsArray) ?? "[]"
    }

    func markLoaded() {
        send(WidgetValidatorRequest(call: .markLoaded))
    }
}

extension RemoteWidgetValidator {
    struct ReplyViolation: Error, Equatable {
        let reason: String
    }

    static func clampedNodes(_ nodes: Int) -> Int {
        return min(max(0, nodes), WidgetValidatorXPCInterface.maxNodes)
    }

    static func clampedCpuMs(_ cpuMs: Double, elapsedMs: Double) -> Double? {
        guard cpuMs.isFinite, cpuMs > 0, elapsedMs.isFinite, elapsedMs > 0 else {
            return nil
        }
        return min(cpuMs, elapsedMs, 60_000)
    }

    private static func json(_ text: String) -> Value? {
        guard text.utf8.count <= WidgetValidatorXPCInterface.maxReplyBytes else { return nil }
        return LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: WidgetValidatorXPCInterface.maxReplyBytes, maxNodes: 2_000_000)
    }

    private static func fields(_ value: Value) -> Any {
        switch value {
        case .null: return NSNull()
        case let .bool(item): return item
        case let .int(item): return item
        case let .double(item): return item
        case let .string(item): return item
        case let .record(item): return Dictionary(uniqueKeysWithValues: item.map { ($0.key, fields($0.value)) })
        case let .list(item): return item.map(fields)
        case .spans: return NSNull()
        }
    }

    static func array(_ text: String) -> [Any]? {
        guard text.utf8.first == 91, case let .list(list)? = json(text) else { return nil }
        return list.map(fields)
    }

    static func opsArray(_ text: String) -> Bool {
        guard text.utf8.first == 91, case let .list(list)? = json(text), list.count <= WidgetValidatorXPCInterface.maxOpsPerBatch else {
            return false
        }
        return list.allSatisfy {
            if case .record = $0 { return true }
            return false
        }
    }

    static func stringArray(_ text: String) -> Bool {
        guard text.utf8.first == 91, case let .list(list)? = json(text), list.count <= WidgetValidatorXPCInterface.maxListEntries else {
            return false
        }
        return list.allSatisfy {
            if case .string = $0 { return true }
            return false
        }
    }

    static func object(_ text: String) -> Bool {
        guard text.utf8.first == 123, case .record? = json(text) else { return false }
        return true
    }

    static func renderBatch(_ reply: WidgetValidatorReply, canvas: [Int: WidgetCanvasBatch], placeholders: [(id: Int, key: Int)]?, typed: Bool, strict: Bool) -> Result<TrustedValidator.RenderBatch, ReplyViolation> {
        if reply.canvasIds != nil || reply.canvasKeys != nil {
            guard reply.text == nil else {
                return .failure(ReplyViolation(reason: "the widget validator sent both ops and canvas ids"))
            }
            return canvasBatch(ids: reply.canvasIds ?? [], keys: reply.canvasKeys ?? [], canvas: canvas, placeholders: placeholders, typed: typed, strict: strict)
        }
        guard let json = reply.text else {
            return .success(.empty)
        }
        guard let list = array(json) else {
            return .failure(ReplyViolation(reason: "the widget validator sent ops that are not a JSON array"))
        }
        guard list.count <= WidgetValidatorXPCInterface.maxOpsPerBatch else {
            return .failure(ReplyViolation(reason: "the widget validator sent \(list.count) ops in one batch (max \(WidgetValidatorXPCInterface.maxOpsPerBatch))"))
        }
        var ops: [WidgetOp] = []
        if typed {
            ops.reserveCapacity(list.count)
        }
        for item in list {
            guard let fields = item as? [String: Any] else {
                return .failure(ReplyViolation(reason: "the widget validator sent an op that is not a JSON object"))
            }
            if typed {
                ops.append(WidgetOp(fields))
            }
        }
        if list.isEmpty {
            return .success(.empty)
        }
        return .success(typed ? .ops(ops) : .json(json))
    }

    static func canvasBatch(ids: [Int], keys: [Int], canvas: [Int: WidgetCanvasBatch], placeholders: [(id: Int, key: Int)]?, typed: Bool, strict: Bool) -> Result<TrustedValidator.RenderBatch, ReplyViolation> {
        guard typed else {
            return .failure(ReplyViolation(reason: "the widget validator sent canvas ids for a renderer that takes JSON"))
        }
        guard !ids.isEmpty, ids.count == keys.count, ids.count <= canvas.count else {
            return .failure(ReplyViolation(reason: "the widget validator sent \(ids.count) canvas ids for \(keys.count) keys and \(canvas.count) batches"))
        }
        var previous = Int.min
        var ops: [WidgetOp] = []
        ops.reserveCapacity(ids.count)
        for (id, key) in zip(ids, keys) {
            guard key > previous else {
                return .failure(ReplyViolation(reason: "the widget validator sent canvas batches out of order or twice"))
            }
            previous = key
            guard let batch = canvas[key] else {
                return .failure(ReplyViolation(reason: "the widget validator named a canvas batch it was not sent"))
            }
            if let placeholders, !placeholders.contains(where: { $0.id == id && $0.key == key }) {
                return .failure(ReplyViolation(reason: "the widget validator moved a canvas batch to another element"))
            }
            guard WidgetCanvasReplies.passes(batch, strict: strict) else {
                return .failure(ReplyViolation(reason: "the widget validator passed a canvas batch outside the envelope"))
            }
            ops.append(WidgetOp(canvas: id, batch: batch))
        }
        return .success(.ops(ops))
    }
}
