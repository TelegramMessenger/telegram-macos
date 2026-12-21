import Foundation
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetEngineXPC
import LiteHTML

public final class WidgetValidatorSession: NSObject, WidgetValidatorServiceXPC {
    static let defaultIconResolver: WidgetAssetResolver = { LHImages.iconPNGDataURL($0) }
    static var iconResolver: WidgetAssetResolver = defaultIconResolver
    private let lock = NSLock()
    private var validator: TrustedValidator?
    private var diagnostics: [[String]] = []
    private var cpuMs: Double = 0
    private let sandboxed: Bool
    private let resources: SandboxResources
    private let requiredBackend: QuickJSBackend?
    private var closed = false
    private var strict = false
    private var ownedThread: JSThread?

    init(sandboxed: Bool, resources: SandboxResources, requiredBackend: QuickJSBackend?) {
        self.sandboxed = sandboxed
        self.resources = resources
        self.requiredBackend = requiredBackend
    }

    deinit { ownedThread?.stop() }

    private var current: TrustedValidator? {
        lock.lock()
        defer { lock.unlock() }
        return closed ? nil : validator
    }

    public func close() {
        lock.lock()
        closed = true
        validator = nil
        let thread = ownedThread
        ownedThread = nil
        lock.unlock()
        thread?.stop()
    }

    private func record(_ kind: String, _ detail: String) {
        lock.lock()
        if diagnostics.count < WidgetValidatorXPCInterface.maxDiagnostics {
            diagnostics.append([String(kind.prefix(64)), String(detail.prefix(WidgetValidatorXPCInterface.maxDiagnosticBytes))])
        }
        lock.unlock()
    }

    private func charge(_ ms: Double) {
        lock.lock()
        cpuMs += ms
        lock.unlock()
    }

    private func drain() -> (diagnostics: [[String]], cpuMs: Double) {
        lock.lock()
        defer {
            diagnostics.removeAll()
            cpuMs = 0
            lock.unlock()
        }
        return (diagnostics, cpuMs)
    }

    public func validatorOpen(theme: String, shared: Bool, icons: Bool, reply: @escaping (String?) -> Void) {
        guard sandboxed else {
            return reply("the widget validator service is not sandboxed")
        }
        if let requiredBackend, QuickJSBackend.validatorDefault != requiredBackend {
            return reply("the widget validator service runs only \(requiredBackend.rawValue)")
        }
        lock.lock()
        guard validator == nil, !closed else {
            lock.unlock()
            return reply("the widget validator is already open")
        }
        let thread = shared ? TrustedValidator.sharedThreadForNextValidator() : JSThread(name: "widget.validator.service")
        thread.operationWatchdog = { WidgetNativeWatchdog.shared.begin() }
        #if DEBUG
        thread.async { WidgetParseProbe.markServiceThread() }
        #endif
        let made = TrustedValidator.background(theme: String(theme.prefix(16)), resources: resources, thread: thread) { [weak self] kind, detail in
            self?.record(kind, detail)
        }
        validator = made
        if !shared { ownedThread = thread }
        lock.unlock()
        made.setCpuSink { [weak self] ms in self?.charge(ms) }
        made.setAssetResolver(icons ? Self.iconResolver : nil)
        reply(nil)
    }

    private func applyOneWay(_ request: WidgetValidatorRequest, to validator: TrustedValidator) -> Bool {
        switch request.call {
        case .policy:
            if let policy = request.text.flatMap(SandboxPolicy.init(rawValue:)) {
                validator.setPolicy(policy)
                lock.lock()
                strict = policy == .strict
                lock.unlock()
            }
            return true
        case .nativeScrolling:
            validator.setNativeScrolling(request.flag == true)
            return true
        case .nativeModel:
            validator.useNativeModel(request.flag == true)
            return true
        case .warm:
            let texts = request.texts ?? []
            validator.perform { validator.warmStylesheets(texts) }
            return true
        case .collectGarbage:
            validator.collectGarbage()
            return true
        case .icons:
            validator.setAssetResolver(request.flag == true ? Self.iconResolver : nil)
            return true
        case .markLoaded:
            validator.markLoaded()
            return true
        default:
            return false
        }
    }

    public func validatorSend(_ request: Data) {
        guard let validator = current, let request = WidgetValidatorXPCInterface.decode(WidgetValidatorRequest.self, from: request, max: WidgetValidatorXPCInterface.maxRequestBytes) else {
            return
        }
        if !applyOneWay(request, to: validator) {
            record("protocol-violation", "\(request.call.rawValue) needs an answer")
        }
    }

    public func validatorCall(_ request: Data, reply: @escaping (Data) -> Void) {
        guard let validator = current else {
            return reply(WidgetValidatorXPCInterface.encode(WidgetValidatorReply(stopped: "the widget validator is not open")))
        }
        guard let request = WidgetValidatorXPCInterface.decode(WidgetValidatorRequest.self, from: request, max: WidgetValidatorXPCInterface.maxRequestBytes) else {
            return reply(WidgetValidatorXPCInterface.encode(WidgetValidatorReply(stopped: "unreadable widget validator request")))
        }
        var answer = WidgetValidatorReply()
        switch request.call {
        case .reset:
            validator.reset(theme: String((request.text ?? "light").prefix(16)))
            lock.lock()
            strict = false
            lock.unlock()
            validator.setCpuSink { [weak self] ms in self?.charge(ms) }
        case .setTheme:
            answer.text = validator.setTheme(String((request.text ?? "light").prefix(16)))
        case .ops:
            let canvas = request.canvas.flatMap(SandboxRemoteCoding.decodeCanvas) ?? [:]
            let typed = request.flag == true
            answer = Self.reply(validator.processOpsForRenderer(request.text ?? "[]", canvas: canvas, typed: typed), canvas: canvas, strict: isStrict)
        case .binary:
            guard let words = request.words, let strings = request.strings, let payload = SandboxRemoteCoding.decodeBinary(words: words, strings: strings) else {
                record("protocol-violation", "malformed binary ops for the validator")
                break
            }
            let canvas = request.canvas.flatMap(SandboxRemoteCoding.decodeCanvas) ?? [:]
            answer = Self.reply(validator.processBinary(payload, canvas: canvas, typed: request.flag == true), canvas: canvas, strict: isStrict)
        case .query:
            answer.text = validator.validateQuery(request.text ?? "")
        case .queryForRenderer:
            answer.text = validator.validateQueryForRenderer(request.text ?? "")
        case .rewriteMediaQuery:
            answer.text = validator.rewriteMediaQuery(request.text ?? "")
        case .listen:
            answer.text = validator.validateListen(request.text ?? "[]")
        case .preventDefault:
            answer.text = validator.validatePreventDefault(request.text ?? "[]")
        case .anim:
            answer.text = validator.validateAnim(request.text ?? "[]")
        case .markLoaded, .warm, .policy, .nativeScrolling, .nativeModel, .collectGarbage, .icons:
            _ = applyOneWay(request, to: validator)
        }
        answer.nodes = validator.nodeCount
        answer.stopped = validator.stopped
        let drained = drain()
        answer.diagnostics = drained.diagnostics
        answer.cpuMs = drained.cpuMs
        reply(WidgetValidatorXPCInterface.encode(answer))
    }

    private var isStrict: Bool {
        lock.lock()
        defer { lock.unlock() }
        return strict
    }

    static func reply(_ batch: TrustedValidator.RenderBatch, canvas: [Int: WidgetCanvasBatch], strict: Bool) -> WidgetValidatorReply {
        switch batch {
        case .empty:
            return WidgetValidatorReply()
        case .json(let json):
            return WidgetValidatorReply(text: json)
        case .ops(let ops):
            if let keys = canvasKeys(ops, canvas: canvas, strict: strict) {
                return WidgetValidatorReply(canvasIds: ops.map { $0.id }, canvasKeys: keys)
            }
            return WidgetValidatorReply(text: WidgetOp.json(ops))
        }
    }

    static func canvasKeys(_ ops: [WidgetOp], canvas: [Int: WidgetCanvasBatch], strict: Bool) -> [Int]? {
        guard !ops.isEmpty, ops.count <= canvas.count else {
            return nil
        }
        let sent = canvas.sorted { $0.key < $1.key }
        var next = 0
        var keys: [Int] = []
        keys.reserveCapacity(ops.count)
        for op in ops {
            guard op.kind == .canvas, let validated = op.canvas, WidgetCanvasReplies.passes(validated, strict: strict) else {
                return nil
            }
            guard let index = sent[next...].firstIndex(where: { $0.value.words == validated.words && $0.value.strings == validated.strings }) else {
                return nil
            }
            keys.append(sent[index].key)
            next = index + 1
        }
        return keys
    }
}
