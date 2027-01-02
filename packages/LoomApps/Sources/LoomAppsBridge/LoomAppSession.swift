import Foundation
import LoomApp
import LoomAppsCore
import LoomTelegramAPI
import TelegramRust

public final class LoomAppSession {
    public enum Phase: Equatable { case starting, running, ended(String) }

    public static let reloadInterval: TimeInterval = 0.5
    public static let stopGrace: TimeInterval = 2
    public static let maximumLog = 64

    public private(set) var manifest: LoomAppManifest
    public var id: String { manifest.id }
    public var onEnd: ((LoomAppSession) -> Void)?
    public var onLog: ((LoomAppSession, String) -> Void)?

    private let handle: UInt64
    private let store: LoomAppStore
    private let hooks: LoomAppsHooks
    private let helper: URL
    private let extraArguments: [String]
    private let compileQueue = DispatchQueue(label: "loomapps.compile", qos: .userInitiated)
    private var process: LoomAppProcess?
    private var channel: LoomAppChannel? { process?.channel }
    private var subscriptions: [Int: () -> Void] = [:]
    private var calls: [Int: LoomCallToken] = [:]
    private var broker: TelegramWriteBroker?
    private var confirmer: TelegramWriteConfirmer?
    private var reloadTimer: Timer?
    private var probes: [([String: Value]) -> Void] = []

    init(manifest: LoomAppManifest, approved: Set<String>, store: LoomAppStore, hooks: LoomAppsHooks, helper: URL, extraArguments: [String] = []) {
        self.manifest = manifest
        self.store = store
        self.hooks = hooks
        self.helper = helper
        self.extraArguments = extraArguments
        self.handle = LoomAppPolicy.openSession(manifest, approved: approved)
    }

    deinit { _ = loom_bridge_free(handle) }

    public var phase: Phase { snapshot().phase }
    public var log: [String] { snapshot().log }
    public var lastDiagnostic: LoomAppCompileFailure? { snapshot().diagnostic }
    public var documentsSent: Int { snapshot().documentsSent }
    public var grants: Set<String> { snapshot().grants }
    public var processIdentifier: Int32 {
        guard let process else { return 0 }
        return process.processIdentifier
    }

    func start() throws {
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { throw LoomAppStoreError("helper_missing", "Telegram Apps is missing from this build.") }
        let process = try LoomAppProcess(helper: helper, arguments: ["--app", id] + extraArguments, label: "loomapps.session." + id) { [weak self] reason in
            DispatchQueue.main.async { self?.step(Self.pack(10) { $0.append(counted: reason.utf8) }) }
        }
        process.channel.onFrame = { [weak self] frame in
            guard let self, var input = frame.pack(op: 12 | (self.process?.isContained == true ? 2 : 0) | (self.hooks.isDark() ? 1 : 0)) else { return }
            LoomAppPolicy.appendTarget(for: frame, to: &input)
            self.step(input, frame: frame)
        }
        process.channel.onEnd = { [weak self] reason in self?.step([1, reason.rawValue]) }
        self.process = process
        process.channel.start()
        step(Self.pack(0) { $0.append(littleEndian: Int64(process.processIdentifier)) })
    }

    public func stop() {
        guard control([5]) else { return }
        channel?.send(LoomAppFrame(.quit))
        channel?.close()
        let process = self.process
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopGrace) { if process?.isRunning == true { process?.terminate() } }
    }

    public func reload() {
        guard control([0]) else { return }
        let stamp = store.stamp(id) ?? ""
        let loaded = Result { try store.source(id) }
        step(Self.pack(3) {
            if case let .failure(error) = loaded { $0.append(strings: [stamp, error.localizedDescription]) } else { $0.append(strings: [stamp]) }
        }, source: try? loaded.get())
    }

    public func setDark(_ dark: Bool) { step([5, dark ? 1 : 0]) }
    func tap(_ elementID: String) { step(Self.pack(6) { $0.append(counted: elementID.utf8) }) }

    public func probe(options: [String: Value] = [:], _ completion: @escaping ([String: Value]) -> Void) {
        guard let channel, control([1]) else { return completion([:]) }
        probes.append(completion)
        channel.send(LoomAppFrame(.probe, options))
    }

    private func step(_ input: [UInt8], frame: LoomAppFrame? = nil, source: String? = nil, bytes: Data? = nil) {
        guard let output = telegram_loom_app_manifest((handle << 3) | 6, input, input.count).bytes else { return }
        var reader = TelegramRustReader(output)
        guard let count = reader.count() else { return }
        for _ in 0 ..< count {
            guard let tag = reader.u8() else { return }
            switch tag {
            case 0: if let text = reader.string() { onLog?(self, text) }
            case 1:
                channel?.close()
                if process?.isRunning == true { process?.terminate() }
            case 3:
                guard let packed = reader.slice(), let message = packed.dropFirst().first else { return }
                let blob = message == 0 ? (store.icon(id) ?? Data()) : (message == 1 ? (bytes ?? Data()) : Data())
                channel?.sendPacked(Array(packed) + blob)
            case 4:
                reload()
                reloadTimer?.invalidate()
                let timer = Timer(fire: Date(timeIntervalSinceNow: Self.reloadInterval), interval: Self.reloadInterval, repeats: true) { [weak self] _ in
                    if let self, self.control(Self.pack(4) { $0.append(counted: (self.store.stamp(self.id) ?? "").utf8) }) { self.reload() }
                }
                RunLoop.main.add(timer, forMode: .common)
                reloadTimer = timer
            case 5:
                guard let generation = reader.u64(), let sourceID = reader.string(), let source else { return }
                compileQueue.async { [weak self, compile = hooks.compile] in
                    let result = compile(source, sourceID)
                    DispatchQueue.main.async { [weak self] in
                        self?.step(Self.pack(4) {
                            $0.append(littleEndian: generation)
                            if case let .failure(failure) = result {
                                $0.append(counted: failure.message.utf8)
                                $0.append(littleEndian: Int64(failure.line))
                                $0.append(littleEndian: Int64(failure.column))
                            }
                        }, bytes: try? result.get())
                    }
                }
            case 6:
                guard let sub = reader.word(Int64.self), let name = reader.string() else { return }
                startRead(Int(sub), name: name, arguments: frame?.list("args") ?? [])
            case 7: if let sub = reader.word(Int64.self) { subscriptions.removeValue(forKey: Int(sub))?() }
            case 8:
                guard let callID = reader.word(Int64.self) else { return }
                let parts = reader.strings()
                if let peer = parts.first { reply(Int(callID), ok: true, .bool(hooks.openChat(peer, parts.count > 1 ? parts[1] : nil))) }
            case 9:
                guard let callID = reader.word(Int64.self), let name = reader.string() else { return }
                startWrite(Int(callID), name: name, arguments: frame?.list("args") ?? [])
            case 10: if let callID = reader.word(Int64.self) { calls.removeValue(forKey: Int(callID))?.cancel() }
            case 11: if let frame, !probes.isEmpty { probes.removeFirst()(frame.fields) }
            case 12:
                reloadTimer?.invalidate()
                reloadTimer = nil
                probes.forEach { $0([:]) }
                probes.removeAll()
                channel?.close()
                onEnd?(self)
            default: return
            }
        }
    }

    private func startRead(_ sub: Int, name: String, arguments: [Value]) {
        guard let source = TelegramReadSource(rawValue: name), let backend = hooks.readBackend(), let validated = TelegramReadArguments(validating: source, values: arguments) else {
            return step(Self.pack(9) { $0.append(littleEndian: Int64(sub)) })
        }
        subscriptions[sub] = {}
        let cancel = backend.start(source, arguments: validated, emit: { [weak self] value in
            DispatchQueue.main.async {
                guard let self, self.control(Self.pack(2) { $0.append(littleEndian: Int64(sub)) }), let channel = self.channel else { return }
                if !channel.send(LoomAppFrame(.emit, ["sub": .int(sub), "value": value])) { self.step(Self.pack(8) { $0.append(littleEndian: Int64(sub)) }) }
            }
        }, complete: { [weak self] in
            DispatchQueue.main.async { self?.step(Self.pack(9) { $0.append(littleEndian: Int64(sub)) }) }
        })
        if subscriptions[sub] == nil { cancel() } else { subscriptions[sub] = cancel }
    }

    private func startWrite(_ callID: Int, name: String, arguments: [Value]) {
        guard let operation = TelegramWriteOperation(rawValue: name) else { return }
        let token = LoomCallToken { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.control(Self.pack(3) { $0.append(littleEndian: Int64(callID)) }) else { return }
                self.calls.removeValue(forKey: callID)
                if case let .success(value) = result { self.reply(callID, ok: true, value) }
                else if case let .failure(error) = result { self.reply(callID, ok: false, error.value) }
            }
        }
        calls[callID] = token
        if broker == nil {
            confirmer = hooks.confirmer(manifest)
            broker = TelegramWriteBroker(pluginId: "app." + id, pluginName: manifest.title, backend: hooks.writeBackend(), confirmer: confirmer, isPeerVisible: hooks.isPeerVisible)
        }
        broker?.invoke(operation, values: arguments, trust: .user, grants: Set(grants.map(TelegramReadPermission.init(rawValue:))), call: LoomCall(trust: .user, token: token, send: { _, _ in }))
    }

    private func reply(_ callID: Int, ok: Bool, _ value: Value) { channel?.send(LoomAppFrame(.reply, ["call": .int(callID), "ok": .bool(ok), "value": value])) }

    private func control(_ input: [UInt8]) -> Bool {
        var empty: UInt8 = 0
        return telegram_loom_app_id((handle << 3) | 7, input, input.count, &empty, 0) == TELEGRAM_RUST_DONE
    }

    private func snapshot() -> (phase: Phase, documentsSent: Int, diagnostic: LoomAppCompileFailure?, grants: Set<String>, log: [String]) {
        guard let bytes = telegram_loom_app_manifest((handle << 3) | 6, [11], 1).bytes else { preconditionFailure() }
        var reader = TelegramRustReader(bytes)
        guard let tag = reader.u8() else { preconditionFailure() }
        let phase: Phase = tag == 0 ? .starting : (tag == 1 ? .running : .ended(reader.string()!))
        guard let sent = reader.word(Int64.self), let hasDiag = reader.u8() else { preconditionFailure() }
        let diag = hasDiag != 0 ? LoomAppCompileFailure(message: reader.string()!, line: Int(reader.word(Int64.self)!), column: Int(reader.word(Int64.self)!)) : nil
        return (phase, Int(sent), diag, Set(reader.strings()), reader.strings())
    }

    private static func pack(_ code: UInt8, _ fill: (inout [UInt8]) -> Void) -> [UInt8] {
        var out: [UInt8] = [code]
        fill(&out)
        return out
    }
}
