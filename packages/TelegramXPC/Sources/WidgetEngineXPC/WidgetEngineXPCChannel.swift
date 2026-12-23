import LoomAssetWire
import LoomWireBytes
import Foundation
import PlatformServices
import WidgetEngineContract
import WidgetRenderContract
import WidgetSandbox
import WidgetSandboxProtocol

final class WidgetEngineXPCChannel: SandboxRemoteChannel {
    static let openTimeout: TimeInterval = 15
    static let closeTimeout: TimeInterval = 15
    private let channel: IsolatedChannel
    private let receiver: Receiver
    private let features: Set<String>
    private let backend: QuickJSBackend
    fileprivate var initialHTML: String?
    private let priority: WidgetEnginePriority
    private let recovery: WidgetEngineRecoverySession
    private let shared: WidgetEngineRecovery

    init(channels: IsolatedChannels, features: Set<String>, backend: QuickJSBackend = .default, recovery shared: WidgetEngineRecovery = .shared) {
        self.features = features
        self.backend = backend
        self.shared = shared
        let recovery = WidgetEngineRecoverySession(scope: backend.rawValue, recovery: shared)
        self.recovery = recovery
        let receiver = Receiver(recovery: recovery)
        self.receiver = receiver
        let channel = channels.open(.engine, onMessage: receiver.receive, onEnd: { receiver.disconnected() })
        self.channel = channel
        self.priority = WidgetEnginePriority { channels.holdPriority($0 == .hold, for: channel) }
    }

    private func send(_ message: WidgetEngineMessage<WidgetEngineConfiguration>) {
        guard message.isAdmitted else {
            guard case .start = message else { return }
            receiver.disconnected(reason: "invalid widget start options")
            return channel.close()
        }
        channel.send(WidgetEngineWire.input, WidgetEngineWire.encode(message))
    }

    private let closeOnce = Once()
    private var closing = false
    var openTimeout: TimeInterval = WidgetEngineXPCChannel.openTimeout
    var requestTimeout: TimeInterval = 5
    var closeTimeout: TimeInterval = WidgetEngineXPCChannel.closeTimeout
    private let wakeupLock = NSLock()
    private var wakeups = 0
    var timeoutWakeups: Int {
        wakeupLock.lock()
        defer { wakeupLock.unlock() }
        return wakeups
    }
    private func recordTimeoutWakeup() {
        wakeupLock.lock()
        wakeups += 1
        wakeupLock.unlock()
    }

    deinit {
        if !closing { channel.close() }
    }

    func attach(_ sink: SandboxRemoteSink) {
        guard receiver.attach(sink) else { return }
        guard shared.allowsConnection else {
            receiver.disconnected(reason: "the widget engine restart budget was exceeded")
            channel.close()
            return
        }
        let receiver = self.receiver
        let recovery = self.recovery
        let channel = self.channel
        let opened = Once()
        channel.call(WidgetEngineWire.input, WidgetEngineWire.encodeOpen(features: WidgetEngineXPCInterface.encode(features: features), backend: backend.rawValue)) { answer in
            guard let answer, opened.claim() else { return }
            if case .some(nil) = WidgetEngineWire.text(answer) {
                recovery.opened(generation: channel.generation)
            } else {
                receiver.disconnected(reason: (WidgetEngineWire.text(answer) ?? nil) ?? "invalid widget engine answer")
                channel.close()
            }
        }
        let openWork = DispatchWorkItem { [weak self] in
            self?.recordTimeoutWakeup()
            guard opened.claim() else { return }
            receiver.disconnected()
            channel.close()
        }
        opened.attachTimeout(openWork)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + openTimeout, execute: openWork)
    }

    func prewarm(features: Set<String>) { send(.prewarm) }
    func start(html: String, config: SandboxConfig) {
        let html = initialHTML ?? html
        initialHTML = nil
        guard recovery.start(html) else {
            receiver.disconnected(reason: "the widget content is quarantined")
            channel.close()
            return
        }
        send(.start(html: html, config: WidgetEngineConfiguration(config)))
        priority.started(visible: config.visible)
    }

    func event(_ json: String) { send(.event(json)) }
    func activationEvent(_ json: String, gesture: Int) { send(.activationEvent(json, gesture: gesture)) }
    func frame(_ time: Double) { send(.frame(time)) }
    func viewport(innerWidth: Double, innerHeight: Double, dpr: Double) { send(.viewport(width: innerWidth, height: innerHeight, dpr: dpr)) }
    func resize(_ entriesJson: String) { send(.resize(entriesJson)) }
    func theme(_ theme: String, params: [String: String]) { send(.theme(theme, params: params)) }
    func contentSafeArea(_ area: WidgetContentSafeArea) { send(.contentSafeArea(SandboxRemoteCoding.values(safeArea: area))) }
    func setData(_ data: WidgetData) { send(.data(chat: data.chatData, public: data.publicData)) }
    func setVisible(_ visible: Bool) {
        send(.visible(visible))
        priority.visible(visible)
    }

    func pressBegan() { send(.press(began: true)) }
    func pressEnded() { send(.press(began: false)) }
    func stop(reason: String) {
        if reason == "the widget engine callback budget was exceeded" { recovery.failed(attributed: true) }
        send(.stop(reason))
        priority.stopped()
    }

    func answer(request id: Int, outcome: SandboxRemoteOutcome) {
        let wire = SandboxRemoteCoding.wire(outcome: outcome)
        send(.answer(request: id, answered: wire.answered, result: wire.result, failure: wire.failure))
    }
    func collectGarbage() { send(.collectGarbage) }

    private func request<Answer>(_ call: WidgetEngineCall, decode: @escaping (Data) -> Answer?, completion: @escaping (Answer?) -> Void) {
        let once = Once(), channel = self.channel
        let work = DispatchWorkItem { [weak self] in
            self?.recordTimeoutWakeup()
            guard once.claim() else { return }
            completion(nil)
            channel.close()
        }
        once.attachTimeout(work)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + requestTimeout, execute: work)
        channel.call(WidgetEngineWire.input, WidgetEngineWire.encode(call)) { data in
            guard once.claim() else { return }
            let answer = data.flatMap(decode)
            completion(answer)
            if data != nil, answer == nil { channel.close() }
        }
    }

    func morph(html: String, completion: @escaping (Bool) -> Void) {
        guard recovery.start(html) else { return completion(false) }
        request(.morph(html), decode: WidgetEngineWire.flag) { completion($0 == true) }
    }

    func evaluateTrusted(_ code: String, completion: @escaping (String?) -> Void) {
        request(.evaluate(code), decode: { data in
            WidgetEngineWire.text(data).flatMap { ($0?.utf8.count ?? 0) <= 1 << 20 ? .some($0) : nil }
        }, completion: { (answer: String??) in completion(answer ?? nil) })
    }

    func close() {
        guard closeOnce.claim() else { return }
        priority.closed()
        guard recovery.closing() else {
            receiver.close()
            channel.close()
            return
        }
        closing = true
        let channel = self.channel
        let recovery = self.recovery
        let receiver = self.receiver
        let settled = Once()
        let settle: (Bool) -> Void = { alive in
            guard settled.claim() else { return }
            receiver.forgetLoss()
            if alive { recovery.closed() } else { recovery.failed() }
            channel.close()
        }
        receiver.close(onLoss: { settle(false) })
        let closeWork = DispatchWorkItem { [weak self] in
            self?.recordTimeoutWakeup()
            settle(true)
        }
        settled.attachTimeout(closeWork)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + closeTimeout, execute: closeWork)
        channel.call(WidgetEngineWire.ping) { settle($0 != nil) }
    }

    private final class Once {
        private let lock = NSLock()
        private var done = false
        private var timeout: DispatchWorkItem?

        func attachTimeout(_ work: DispatchWorkItem) {
            lock.lock()
            let alreadyDone = done
            if !alreadyDone {
                timeout = work
            }
            lock.unlock()
            if alreadyDone {
                work.cancel()
            }
        }

        func claim() -> Bool {
            lock.lock()
            if done {
                lock.unlock()
                return false
            }
            done = true
            let work = timeout
            timeout = nil
            lock.unlock()
            work?.cancel()
            return true
        }
    }

    private final class Receiver {
        private let lock = NSLock()
        private weak var sink: SandboxRemoteSink?
        private var gone = false
        private var lost = false
        private var onLoss: (() -> Void)?
        private let recovery: WidgetEngineRecoverySession

        init(recovery: WidgetEngineRecoverySession) {
            self.recovery = recovery
        }

        func close(onLoss: (() -> Void)? = nil) {
            lock.lock()
            gone = true
            sink = nil
            let lostAlready = lost
            if !lostAlready { self.onLoss = onLoss }
            lock.unlock()
            if lostAlready { onLoss?() }
        }

        func forgetLoss() {
            lock.lock()
            onLoss = nil
            lock.unlock()
        }

        func attach(_ sink: SandboxRemoteSink) -> Bool {
            lock.lock()
            guard !gone else {
                lock.unlock()
                sink.remoteDisconnected()
                return false
            }
            self.sink = sink
            lock.unlock()
            return true
        }

        private var current: SandboxRemoteSink? {
            lock.lock()
            defer { lock.unlock() }
            return gone ? nil : sink
        }

        func disconnected(reason: String? = nil) {
            lock.lock()
            let sink = gone ? nil : self.sink
            let onLoss = reason == nil ? self.onLoss : nil
            if reason == nil {
                self.onLoss = nil
                lost = true
            }
            gone = true
            lock.unlock()
            onLoss?()
            guard let sink else { return }
            if reason == nil { recovery.failed() }
            if let reason {
                sink.remoteDied(reason.utf8.count <= 4096 ? reason : "invalid widget engine error")
            } else {
                sink.remoteDisconnected()
            }
        }

        func receive(_ message: IsolatedChannel.Message) {
            guard message.attachments.isEmpty else { return disconnected(reason: "invalid widget engine message") }
            if let reply = message.reply {
                guard message.kind == WidgetEngineEvent.query, case let .some(.some(json)) = WidgetEngineWire.text(message.body) else {
                    return disconnected(reason: "invalid widget engine message")
                }
                let answer: (json: String, binary: Data?) = current?.remoteQuery(json) ?? ("{\"error\":\"dead\"}", nil)
                return reply(WidgetEngineWire.encode(answer: answer.json, binary: answer.binary))
            }
            guard let event = WidgetEngineEvent(kind: message.kind, body: message.body) else { return disconnected(reason: "invalid widget engine message") }
            guard let sink = current else { return }
            switch event {
            case .taskStarted:
                recovery.taskStarted()
                sink.remoteTaskStarted()
            case .taskCompleted:
                recovery.taskCompleted()
                sink.remoteTaskCompleted()
            case let .ops(json, canvas): ops(json, canvas: canvas, to: sink)
            case let .binaryOps(words, strings, canvas): binaryOps(words: words, strings: strings, canvas: canvas, to: sink)
            case let .listen(json): sink.remoteListen(json)
            case let .preventDefault(json): sink.remotePreventDefault(json)
            case let .anim(json): sink.remoteAnim(json)
            case .requestsFrame: sink.remoteRequestsFrame()
            case let .log(level, text): sink.remoteLog(level: level, text: text)
            case let .diag(kind, detail): sink.remoteDiag(kind: kind, detail: detail)
            case let .bridge(method, args): bridge(method, args: args)
            case let .copyText(text): sink.remoteCopyText(text)
            case let .request(id, data, wallet): sink.remoteRequest(id: id, data: data, wallet: wallet)
            case let .wallet(id, payload): wallet(id, payload: payload)
            case let .storage(payload): storage(payload)
            case let .resizeAnchor(edge): sink.remoteResizeAnchor(edge)
            case let .watchesPublicData(on): sink.remoteWatchesPublicData(on)
            case .loaded: sink.remoteLoaded()
            case let .stats(values): stats(values, to: sink)
            case let .died(reason): disconnected(reason: reason)
            }
        }

        private func decode(on sink: SandboxRemoteSink, bytes: Int, _ body: @escaping () -> Void) {
            if let client = sink as? SandboxRemoteClient {
                client.remoteDecode(bytes: bytes, body)
            } else {
                body()
            }
        }

        private func ops(_ json: String, canvas: Data?, to sink: SandboxRemoteSink) {
            guard json.utf8.count <= 32 << 20, (canvas?.count ?? 0) <= 32 << 20,
                  json.utf8.count + (canvas?.count ?? 0) <= 32 << 20 else { return disconnected(reason: "the widget callback payload was too large") }
            decode(on: sink, bytes: json.utf8.count + (canvas?.count ?? 0)) { [self] in
                guard let decoded = self.decodeCanvas(canvas) else { return sink.remoteDiag(kind: "protocol-violation", detail: "malformed canvas payload from the engine") }
                sink.remoteOps(json, canvas: decoded)
            }
        }

        private func binaryOps(words: Data, strings: Data, canvas: Data?, to sink: SandboxRemoteSink) {
            guard words.count <= 32 << 20, strings.count <= 32 << 20, (canvas?.count ?? 0) <= 32 << 20,
                  words.count + strings.count + (canvas?.count ?? 0) <= 32 << 20 else { return disconnected(reason: "the widget callback payload was too large") }
            decode(on: sink, bytes: words.count + strings.count + (canvas?.count ?? 0)) { [self] in
                guard let payload = Self.decodeBinary(words: words, strings: strings), let decoded = self.decodeCanvas(canvas) else {
                    return sink.remoteDiag(kind: "protocol-violation", detail: "malformed binary ops from the engine")
                }
                sink.remoteBinaryOps(payload, canvas: decoded)
            }
        }

        private static func decodeBinary(words: Data, strings: Data) -> BinaryOpsPayload? {
            guard words.count % 4 == 0, words.count <= 32 << 20, strings.count <= 32 << 20 else { return nil }
            return BinaryOpsPayload(words: LoomWireBytes.signedWords32(words), strings: Array(strings))
        }

        private func decodeCanvas(_ data: Data?) -> [Int: WidgetCanvasBatch]? {
            guard let data = data, !data.isEmpty else {
                return [:]
            }
            return SandboxRemoteCoding.decodeCanvas(data)
        }

        private func bridge(_ method: String, args: Data) {
            guard let client = current as? SandboxRemoteClient, method.utf8.count <= 64 else { return }
            guard args.count <= LoomAssetValuePayload.Limits.widgetCallback.replyBytes else {
                return disconnected(reason: "the widget bridge payload was too large")
            }
            client.remotePreparedBridge(method: method, bytes: args.count) {
                (try? LoomAssetValuePayload.decode(args, limits: .widgetCallback))?.foundationObject as? [Any]
            }
        }
        private func wallet(_ id: Int, payload: Data) {
            guard let client = current as? SandboxRemoteClient else { return }
            guard payload.count <= LoomAssetValuePayload.Limits.widgetCallback.replyBytes else {
                return disconnected(reason: "the widget wallet payload was too large")
            }
            client.remotePreparedWallet(id: id, bytes: payload.count) {
                (try? LoomAssetValuePayload.decode(payload, limits: .widgetCallback))?.foundationObject as? [Any]
            }
        }
        private func storage(_ payload: Data) {
            guard let client = current as? SandboxRemoteClient else { return }
            guard payload.count <= LoomAssetValuePayload.Limits.widgetCallback.replyBytes else {
                return disconnected(reason: "the widget storage payload was too large")
            }
            client.remotePreparedStorage(bytes: payload.count) {
                (try? LoomAssetValuePayload.decode(payload, limits: .widgetCallback))?.foundationObject as? [String: Any]
            }
        }
        private func stats(_ values: Data, to sink: SandboxRemoteSink) {
            guard values.count <= 512 else { return disconnected(reason: "the widget stats payload was too large") }
            decode(on: sink, bytes: values.count) {
                guard let doubles = WidgetEngineXPCInterface.decode(doubles: values, max: 64), let stats = SandboxRemoteCoding.decodeStats(doubles) else { return }
                sink.remoteStats(stats)
            }
        }
    }
}

extension WidgetEngineConfiguration {
    init(_ source: SandboxConfig) {
        self.init(width: source.innerWidth, height: source.innerHeight, scale: source.devicePixelRatio, theme: source.theme)
        (locale, features, themeParameters) = (source.locale, source.features, source.themeParams)
        (memoryLimitBytes, maximumTimers) = (source.memoryLimitBytes, source.maxTimers)
        (cpuLimit, cpuQuota, cpuQuotaWindow) = (source.cpuLimitMs, source.cpuQuotaMs, source.cpuQuotaWindowMs)
        (cpuKillAfter, mainThreadQuota) = (source.cpuKillAfterMs, source.mainThreadQuotaMs)
        (isVisible, isStrict) = (source.visible, source.policy == .strict)
        contentSafeArea = SandboxRemoteCoding.values(safeArea: source.contentSafeArea)
        (localStorage, sessionStorage) = (source.storage.local, source.storage.session)
        (chatData, publicData) = (source.data.chatData, source.data.publicData)
        let context = source.context
        (isCopy, isPreview, isProfile) = (context.isCopy, context.preview, context.surface == .profile)
        (canQuery, canQueryInBackground, hasWallet) = (context.canQuery, context.backgroundQuery, context.wallet)
        chatType = context.chatType?.rawValue
        guard let viewer = context.viewer else { return }
        (viewerID, viewerFirstName, viewerLastName) = (viewer.id, viewer.firstName, viewer.lastName)
        (viewerUsername, isViewerPremium) = (viewer.username, viewer.isPremium)
    }
}

final class WidgetEnginePriority {
    enum Change: Equatable {
        case hold
        case release
    }

    private let lock = NSLock()
    private let send: (Change) -> Void
    private var running = false
    private var shown = false
    private var held = false
    private var ended = false

    init(send: @escaping (Change) -> Void) {
        self.send = send
    }

    func started(visible: Bool) {
        update { running = true; shown = visible }
    }

    func visible(_ visible: Bool) {
        update { shown = visible }
    }

    func stopped() {
        update { running = false }
    }

    func closed() {
        lock.lock()
        ended = true
        held = false
        lock.unlock()
    }

    private func update(_ apply: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        apply()
        let wanted = running && shown && !ended
        guard wanted != held else { return }
        held = wanted
        send(wanted ? .hold : .release)
    }
}

public enum WidgetEngineXPC {
    public static func install(channels: IsolatedChannels = WidgetServiceHelper.channels) {
        QuickJSBackend.default = .nova
        SandboxEngine.remoteChannelFactory = { features, backend in
            let channel = WidgetEngineXPCChannel(channels: channels, features: features, backend: backend)
            if let initial = Thread.current.threadDictionary[initialHTMLKey] as? InitialHTML {
                channel.initialHTML = initial.source
                initial.source = nil
            }
            return channel
        }
        WidgetValidators.factory = { theme, _, shared, onDiag in RemoteWidgetValidator(channels: channels, theme: theme, shared: shared, onDiag: onDiag) }
        installed = true
    }

    private final class InitialHTML {
        var source: String?

        init(_ source: String) {
            self.source = source
        }
    }

    private static let initialHTMLKey = "Telegram.WidgetEngineXPC.InitialHTML"
    private static var installed = false

    public static func makePreviewHost(html: String, theme: WidgetTheme, width: CGFloat, options: WidgetHost.Options, renderer: Renderer) -> WidgetHost? {
        precondition(Thread.isMainThread)
        guard installed, !html.isEmpty, html.utf8.count <= 4 << 20 else { return nil }
        let initial = InitialHTML(html)
        let scope = Thread.current.threadDictionary
        guard scope[initialHTMLKey] == nil else { return nil }
        scope[initialHTMLKey] = initial
        defer { scope.removeObject(forKey: initialHTMLKey) }
        var options = options
        options.pools = false
        options.sideChannels = []
        guard let host = try? WidgetHost(html: "", theme: theme, width: width, options: options, rendererFactory: { _, _, _ in renderer }) else { return nil }
        guard initial.source == nil else {
            host.destroy()
            return nil
        }
        return host
    }
}
