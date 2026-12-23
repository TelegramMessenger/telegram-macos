import Foundation
import PlatformServices
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetEngineContract
import WidgetEngineCore
import LiteHTML

final class WidgetValidatorSession {
    static let defaultIconResolver: WidgetAssetResolver = { LHImages.iconPNGDataURL($0) }
    static var iconResolver: WidgetAssetResolver = defaultIconResolver
    private let core = WidgetValidatorCore<TrustedValidatorRunner>()
    private let sandboxed: Bool
    private let resources: SandboxResources
    private let requiredBackend: QuickJSBackend?

    init(sandboxed: Bool, resources: SandboxResources, requiredBackend: QuickJSBackend?) {
        self.sandboxed = sandboxed
        self.resources = resources
        self.requiredBackend = requiredBackend
    }

    func close() { core.close() }

    func receive(_ message: IsolatedChannel.Message) -> Bool {
        guard message.attachments.isEmpty else { return false }
        switch (WidgetValidatorCall(rawValue: message.kind), message.reply) {
        case let (.open, reply?):
            guard let options = WidgetValidatorCall.decodeOpen(message.body) else { return false }
            reply(WidgetEngineWire.encode(text: open(theme: options.theme, shared: options.shared, icons: options.icons)))
        case let (.call, reply?): reply(core.call(message.body))
        case (.send, nil): core.send(message.body)
        default: return false
        }
        return true
    }

    private func open(theme: String, shared: Bool, icons: Bool) -> String? {
        guard sandboxed else {
            return "the widget validator service is not sandboxed"
        }
        if let requiredBackend, QuickJSBackend.validatorDefault != requiredBackend {
            return "the widget validator service runs only \(requiredBackend.rawValue)"
        }
        return core.open { [core] in
            TrustedValidatorRunner(theme: theme, shared: shared, icons: icons, resources: resources,
                                   record: { [weak core] in core?.record($0, $1) }, charge: { [weak core] in core?.charge($0) })
        }
    }
}

final class TrustedValidatorRunner: WidgetValidatorRunner {
    private let validator: TrustedValidator
    private let icons: Bool
    private let charge: (Double) -> Void
    private let lock = NSLock()
    private var strict = false
    private var ownedThread: JSThread?

    init(theme: String, shared: Bool, icons: Bool, resources: SandboxResources, record: @escaping (String, String) -> Void, charge: @escaping (Double) -> Void) {
        let thread = shared ? TrustedValidator.sharedThreadForNextValidator() : JSThread(name: "widget.validator.service")
        thread.operationWatchdog = { WidgetNativeWatchdog.shared.begin() }
        #if DEBUG
        thread.async { WidgetParseProbe.markServiceThread() }
        #endif
        validator = TrustedValidator.background(theme: String(theme.prefix(16)), resources: resources, thread: thread, onDiag: record)
        self.icons = icons
        self.charge = charge
        if !shared { ownedThread = thread }
    }

    deinit { ownedThread?.stop() }

    var nodeCount: Int { validator.nodeCount }
    var stopped: String? { validator.stopped }

    func begin() {
        validator.setCpuSink(charge)
        validator.setAssetResolver(icons ? WidgetValidatorSession.iconResolver : nil)
    }

    func close() {
        lock.lock()
        let thread = ownedThread
        ownedThread = nil
        lock.unlock()
        thread?.stop()
    }

    private var isStrict: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return strict
        }
        set {
            lock.lock()
            strict = newValue
            lock.unlock()
        }
    }

    func apply(_ request: WidgetValidatorRequest) {
        switch request.call {
        case .policy:
            guard let policy = request.text.flatMap(SandboxPolicy.init(rawValue:)) else { return }
            validator.setPolicy(policy)
            isStrict = policy == .strict
        case .nativeScrolling: validator.setNativeScrolling(request.flag == true)
        case .nativeModel: validator.useNativeModel(request.flag == true)
        case .warm: validator.perform { [validator] in validator.warmStylesheets(request.texts ?? []) }
        case .collectGarbage: validator.collectGarbage()
        case .icons: validator.setAssetResolver(request.flag == true ? WidgetValidatorSession.iconResolver : nil)
        case .markLoaded: validator.markLoaded()
        default: break
        }
    }

    func answer(_ request: WidgetValidatorRequest) -> WidgetValidatorReply? {
        switch request.call {
        case .reset:
            validator.reset(theme: String((request.text ?? "light").prefix(16)))
            isStrict = false
            validator.setCpuSink(charge)
            return WidgetValidatorReply()
        case .setTheme: return WidgetValidatorReply(text: validator.setTheme(String((request.text ?? "light").prefix(16))))
        case .ops:
            let canvas = request.canvas.flatMap(SandboxRemoteCoding.decodeCanvas) ?? [:]
            return Self.reply(validator.processOpsForRenderer(request.text ?? "[]", canvas: canvas, typed: request.flag == true), canvas: canvas, strict: isStrict)
        case .binary:
            guard let words = request.words, let strings = request.strings, let payload = SandboxRemoteCoding.decodeBinary(words: words, strings: strings) else { return nil }
            let canvas = request.canvas.flatMap(SandboxRemoteCoding.decodeCanvas) ?? [:]
            return Self.reply(validator.processBinary(payload, canvas: canvas, typed: request.flag == true), canvas: canvas, strict: isStrict)
        case .query: return WidgetValidatorReply(text: validator.validateQuery(request.text ?? ""))
        case .queryForRenderer: return WidgetValidatorReply(text: validator.validateQueryForRenderer(request.text ?? ""))
        case .rewriteMediaQuery: return WidgetValidatorReply(text: validator.rewriteMediaQuery(request.text ?? ""))
        case .listen: return WidgetValidatorReply(text: validator.validateListen(request.text ?? "[]"))
        case .preventDefault: return WidgetValidatorReply(text: validator.validatePreventDefault(request.text ?? "[]"))
        case .anim: return WidgetValidatorReply(text: validator.validateAnim(request.text ?? "[]"))
        default: return nil
        }
    }

    private static func reply(_ batch: TrustedValidator.RenderBatch, canvas: [Int: WidgetCanvasBatch], strict: Bool) -> WidgetValidatorReply {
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

    private static func canvasKeys(_ ops: [WidgetOp], canvas: [Int: WidgetCanvasBatch], strict: Bool) -> [Int]? {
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
