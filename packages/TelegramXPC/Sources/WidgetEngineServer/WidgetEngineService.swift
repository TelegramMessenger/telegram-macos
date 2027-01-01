import LoomAssetCore
import LoomAssetWire
import Foundation
import PlatformServices
import ServiceSandbox
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
import WidgetEngineContract
import WidgetEngineCore
import WidgetRenderContract

public final class WidgetEngineService {
    public static func configured(resources: SandboxResources? = nil) -> WidgetEngineService {
        QuickJSBackend.useNovaEverywhere()
        let service = WidgetEngineService(resources: resources ?? embeddedResources() ?? .shared)
        service.requiredBackend = .nova
        return service
    }

    public var requiresSandbox = true
    public var requiredBackend: QuickJSBackend?
    private let resources: SandboxResources

    public init(resources: SandboxResources) {
        self.resources = resources
    }

    static func embeddedResources() -> SandboxResources? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(SandboxResources.resourceBundleName), let bundle = Bundle(url: url) else {
            return nil
        }
        return SandboxResources(bundle: bundle)
    }

    private var sandboxed: Bool {
        return !requiresSandbox || ServiceSandbox.isActive
    }

    public func engine(on channel: IsolatedChannel) -> IsolatedChannel.Handlers {
        let session = WidgetEngineSession(channel: channel, sandboxed: sandboxed, resources: resources, requiredBackend: requiredBackend)
        return IsolatedChannel.Handlers(onMessage: session.receive, onEnd: session.close)
    }

    public func validator(on channel: IsolatedChannel) -> IsolatedChannel.Handlers {
        let session = WidgetValidatorSession(sandboxed: sandboxed, resources: resources, requiredBackend: requiredBackend)
        return IsolatedChannel.Handlers(onMessage: { [weak channel] message in
            if !session.receive(message) { channel?.close() }
        }, onEnd: session.close)
    }
}

extension SandboxRemoteServer: WidgetEngineRunner {
    package func apply(_ message: WidgetEngineMessage<WidgetEngineConfiguration>) {
        switch message {
        case .prewarm: prewarm()
        case let .start(html, config): start(html: html, config: SandboxConfig(config))
        case let .event(json): event(json)
        case let .activationEvent(json, gesture): activationEvent(json, gesture: gesture)
        case let .frame(time): frame(time)
        case let .viewport(width, height, dpr): viewport(innerWidth: width, innerHeight: height, dpr: dpr)
        case let .resize(json): resize(json)
        case let .theme(name, params): theme(name, params: params)
        case let .contentSafeArea(values): if let area = SandboxRemoteCoding.safeArea(values) { contentSafeArea(area) }
        case let .data(chat, shared): setData(WidgetData(chatData: chat, publicData: shared))
        case let .visible(visible): setVisible(visible)
        case .press(began: true): pressBegan()
        case .press(began: false): pressEnded()
        case let .stop(reason): stop(reason: reason)
        case let .answer(id, answered, result, failure):
            guard let outcome = SandboxRemoteCoding.outcome(answered: answered, result: result, failure: failure) else { return }
            answer(request: id, outcome: outcome)
        case .collectGarbage: collectGarbage()
        }
    }
}

final class WidgetEngineSession {
    private let core: WidgetEngineCore<SandboxRemoteServer>
    private weak var channel: IsolatedChannel?
    private let sink: ChannelSink
    private let resources: SandboxResources

    init(channel: IsolatedChannel, sandboxed: Bool, resources: SandboxResources, requiredBackend: QuickJSBackend?) {
        self.channel = channel
        self.sink = ChannelSink(channel: channel)
        self.resources = resources
        self.core = WidgetEngineCore(sandboxed: sandboxed, requiredBackend: requiredBackend?.rawValue)
    }

    func close() { core.close() }

    func receive(_ message: IsolatedChannel.Message) {
        guard message.attachments.isEmpty else { return close(channel) }
        if message.kind == WidgetEngineWire.ping, message.body.isEmpty, let reply = message.reply { return reply(Data()) }
        guard message.kind == WidgetEngineWire.input else { return close(channel) }
        switch (WidgetEngineWire.input(message.body), message.reply) {
        case let (.message(message), nil): send(message)
        case let (.open(features, backend), reply?): reply(WidgetEngineWire.encode(text: open(features, backend)))
        case let (.call(call), reply?): answer(call, reply)
        default: close(channel)
        }
    }

    private func close(_ channel: IsolatedChannel?) { channel?.close() }

    private func send(_ message: WidgetEngineMessage<WidgetEngineConfiguration>) {
        let refusal = core.send(message, checked: true)
        guard case .start = message else { return }
        switch refusal {
        case .invalid: sink.remoteDied("invalid widget start options")
        case .notOpen: sink.remoteDiag(kind: "engine-service", detail: "start before open")
        case nil: break
        }
    }

    private func open(_ features: String, _ backend: String) -> String? {
        core.open(features: features, backend: backend) { (features, backend: QuickJSBackend) in
            let made = SandboxRemoteServer(sink: sink, features: features, resources: resources, backend: backend)
            made.engine.queue.operationWatchdog = { WidgetNativeWatchdog.shared.begin() }
            return made
        }
    }

    private func answer(_ call: WidgetEngineCall, _ reply: @escaping (Data) -> Void) {
        switch call {
        case let .morph(html):
            guard let server = core.engine(for: call, checked: true) else { return reply(WidgetEngineWire.encode(flag: false)) }
            server.morph(html: html) { reply(WidgetEngineWire.encode(flag: $0)) }
        case let .evaluate(code):
            guard let server = core.engine(for: call, checked: true) else { return reply(WidgetEngineWire.encode(text: nil)) }
            server.evaluateTrusted(code) { reply(WidgetEngineWire.encode(text: $0)) }
        }
    }
}

final class ChannelSink: SandboxRemoteSink {
    private weak var channel: IsolatedChannel?

    init(channel: IsolatedChannel) { self.channel = channel }

    private func send(_ event: WidgetEngineEvent) {
        var encoded = event.encoded
        if encoded.body.count > WidgetServiceHelper.maximumMessageBytes { encoded = WidgetEngineEvent.died("the widget callback payload was too large").encoded }
        channel?.send(encoded.kind, encoded.body)
    }

    func remoteTaskStarted() { send(.taskStarted) }
    func remoteTaskCompleted() { send(.taskCompleted) }
    func remoteOps(_ json: String, canvas: [Int: WidgetCanvasBatch]) { send(.ops(json, canvas: Self.encode(canvas))) }

    func remoteBinaryOps(_ payload: BinaryOpsPayload, canvas: [Int: WidgetCanvasBatch]) {
        let encoded = SandboxRemoteCoding.encode(binary: payload)
        send(.binaryOps(words: encoded.words, strings: encoded.strings, canvas: Self.encode(canvas)))
    }

    private static func encode(_ canvas: [Int: WidgetCanvasBatch]) -> Data? { canvas.isEmpty ? nil : SandboxRemoteCoding.encode(canvas: canvas) }

    func remoteQuery(_ json: String) -> (json: String, binary: Data?) {
        channel?.callAndWait(WidgetEngineEvent.query, WidgetEngineWire.encode(text: json)).flatMap(WidgetEngineWire.answer) ?? ("{\"error\":\"dead\"}", nil)
    }

    func remoteListen(_ json: String) { send(.listen(json)) }
    func remotePreventDefault(_ json: String) { send(.preventDefault(json)) }
    func remoteAnim(_ json: String) { send(.anim(json)) }
    func remoteRequestsFrame() { send(.requestsFrame) }
    func remoteLog(level: String, text: String) { send(.log(level, text: text)) }
    func remoteDiag(kind: String, detail: String) { send(.diag(kind, detail: detail)) }
    func remoteBridge(method: String, argsJson: String) {
        guard method.utf8.count <= 64 else { return }
        send(.bridge(method, args: Self.preparedJSON(Data(argsJson.utf8))))
    }
    func remoteCopyText(_ text: String) { send(.copyText(text)) }
    func remoteRequest(id: Int, data: String, wallet: Bool) { send(.request(id, data: data, wallet: wallet)) }
    func remoteWallet(id: Int, payload: Data) { send(.wallet(id, payload: Self.preparedJSON(payload))) }
    func remoteStorage(_ commitJson: String) {
        let maximumCharacters = 2 * 12 * SdkPolicy.storageQuotaBytes + 64
        send(.storage(commitJson.utf16.count <= maximumCharacters ? Self.preparedJSON(Data(commitJson.utf8)) : Data()))
    }

    private static func preparedJSON(_ data: Data) -> Data {
        let limits = LoomAssetValuePayload.Limits.widgetCallback
        guard let value = try? LoomAssetJSONParser.parse(data, limits: limits, requiresRecord: false) else { return Data() }
        return (try? LoomAssetValuePayload.encode(value, limits: limits)) ?? Data()
    }
    func remoteResizeAnchor(_ edge: String) { send(.resizeAnchor(edge)) }
    func remoteWatchesPublicData(_ on: Bool) { send(.watchesPublicData(on)) }
    func remoteLoaded() { send(.loaded) }
    func remoteStats(_ stats: SandboxStats) { send(.stats(WidgetEngineXPCInterface.encode(doubles: SandboxRemoteCoding.encode(stats: stats)))) }
    func remoteDied(_ reason: String) { send(.died(reason)) }
    func remoteDisconnected() {}
}

extension SandboxConfig {
    init(_ source: WidgetEngineConfiguration) {
        self.init(innerWidth: source.width, innerHeight: source.height, devicePixelRatio: source.scale, theme: source.theme)
        (memoryLimitBytes, maxTimers) = (source.memoryLimitBytes, source.maximumTimers)
        (cpuLimitMs, cpuQuotaMs, cpuQuotaWindowMs) = (source.cpuLimit, source.cpuQuota, source.cpuQuotaWindow)
        (cpuKillAfterMs, mainThreadQuotaMs) = (source.cpuKillAfter, source.mainThreadQuota)
        (visible, policy) = (source.isVisible, source.isStrict ? .strict : .compat)
        (features, themeParams, locale) = (source.features, source.themeParameters, source.locale)
        contentSafeArea = SandboxRemoteCoding.safeArea(source.contentSafeArea) ?? contentSafeArea
        storage = WidgetStorage(local: source.localStorage, session: source.sessionStorage)
        data = WidgetData(chatData: source.chatData, publicData: source.publicData)
        let viewer = source.viewerID.map {
            WidgetViewer(id: $0, firstName: source.viewerFirstName, lastName: source.viewerLastName, username: source.viewerUsername, isPremium: source.isViewerPremium)
        }
        context = WidgetContext(isCopy: source.isCopy, canQuery: source.canQuery, backgroundQuery: source.canQueryInBackground,
                                chatType: source.chatType.flatMap(WidgetChatType.init), viewer: viewer, preview: source.isPreview,
                                wallet: source.hasWallet, surface: source.isProfile ? .profile : .message)
    }
}
