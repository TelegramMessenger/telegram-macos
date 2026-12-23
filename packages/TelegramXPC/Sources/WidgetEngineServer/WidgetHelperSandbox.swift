import Foundation
import WidgetEngineCore
import WidgetEngineXPC
import WidgetSandbox
import WidgetSandboxNova
import WidgetSandboxProtocol

final class WidgetHelperSandbox: WidgetHelperEngine {
    typealias Backend = QuickJSBackend

    let server: SandboxRemoteServer
    private let outbox: WidgetCallbackOutbox

    init(features: Set<String>, backend: QuickJSBackend, resources: SandboxResources, outbox: WidgetCallbackOutbox) {
        self.outbox = outbox
        server = SandboxRemoteServer(sink: WidgetHelperSink(outbox), features: features, resources: resources, backend: backend)
        server.engine.queue.operationWatchdog = { WidgetNativeWatchdog.shared.begin() }
    }

    static func core(sandboxed: Bool) -> WidgetHelperCore<WidgetHelperSandbox, TrustedValidatorRunner> {
        QuickJSBackend.useNovaEverywhere()
        let resources = WidgetEngineService.embeddedResources() ?? .shared
        return WidgetHelperCore(sandboxed: sandboxed, requiredBackend: QuickJSBackend.nova.rawValue, validatorBackend: { QuickJSBackend.validatorDefault.rawValue }, makeEngine: {
            WidgetHelperSandbox(features: $0, backend: $1, resources: resources, outbox: $2)
        }, makeValidator: { theme, shared, icons, core in
            TrustedValidatorRunner(theme: theme, shared: shared, icons: icons, resources: resources,
                                   record: { [weak core] in core?.record($0, $1) }, charge: { [weak core] in core?.charge($0) })
        })
    }

    func apply(_ message: WidgetEngineMessage<WidgetEngineConfiguration>) { server.apply(message, configuration: SandboxConfig.init) }
    func close() { server.close() }

    func perform(_ call: WidgetEngineCall, id: Int) {
        switch call {
        case let .morph(html): server.morph(html: html) { [outbox] in outbox.emit(.morphed(call: id, $0)) }
        case let .evaluate(code): server.evaluateTrusted(code) { [outbox] in outbox.emit(.evaluated(call: id, $0)) }
        }
    }
}

final class WidgetHelperSink: SandboxRemoteSink {
    private let outbox: WidgetCallbackOutbox

    init(_ outbox: WidgetCallbackOutbox) { self.outbox = outbox }

    func remoteTaskStarted() { outbox.emit(.signal(.taskStarted)) }
    func remoteTaskCompleted() { outbox.emit(.signal(.taskCompleted)) }
    func remoteOps(_ json: String, canvas: [Int: WidgetCanvasBatch]) { outbox.emit(.ops(json, canvas: Self.encode(canvas))) }
    func remoteBinaryOps(_ payload: BinaryOpsPayload, canvas: [Int: WidgetCanvasBatch]) {
        let batch = SandboxRemoteCoding.encode(binary: payload)
        outbox.emit(.binaryOps(words: batch.words, strings: batch.strings, canvas: Self.encode(canvas)))
    }
    func remoteQuery(_ json: String) -> (json: String, binary: Data?) { (outbox.query(json), nil) }
    func remoteListen(_ json: String) { outbox.emit(.message(.listen, json)) }
    func remotePreventDefault(_ json: String) { outbox.emit(.message(.preventDefault, json)) }
    func remoteAnim(_ json: String) { outbox.emit(.message(.anim, json)) }
    func remoteRequestsFrame() { outbox.emit(.signal(.requestsFrame)) }
    func remoteLog(level: String, text: String) { outbox.emit(.log(level: level, text)) }
    func remoteDiag(kind: String, detail: String) { outbox.emit(.diagnostic(kind: kind, detail)) }
    func remoteBridge(method: String, argsJson: String) {
        guard let method = WidgetEngineCallback.Bridge(rawValue: method),
              let arguments = try? JSONDecoder().decode([String].self, from: Data(argsJson.utf8)) else { return }
        outbox.emit(.bridge(method, arguments))
    }
    func remoteCopyText(_ text: String) { outbox.emit(.copyText(text)) }
    func remoteRequest(id: Int, data: String, wallet: Bool) { outbox.emit(.request(id: id, data: data, wallet: wallet)) }
    func remoteWallet(id: Int, payload: Data) {
        let call = (try? JSONSerialization.jsonObject(with: payload)) as? [Any] ?? []
        guard call.count == 4, let method = (call[1] as? String).flatMap(WidgetEngineCallback.Wallet.init), var fields = call[2] as? [String: Any],
              let data = call[3] as? String, let messages = (fields.removeValue(forKey: "messages") ?? [Any]()) as? [[String: String]] else { return }
        let validUntil = fields.removeValue(forKey: "valid_until")
        guard validUntil == nil || validUntil is Int, let texts = fields as? [String: String] else { return }
        outbox.emit(.wallet(id: id, method, validUntil: validUntil as? Int, fields: texts, messages: messages, data: data))
    }
    func remoteStorage(_ commitJson: String) {
        guard let areas = try? JSONDecoder().decode([String: [String: String]].self, from: Data(commitJson.utf8)) else { return }
        outbox.emit(.storage(local: areas["local"], session: areas["session"]))
    }
    func remoteResizeAnchor(_ edge: String) { outbox.emit(.signal(edge == WidgetResizeAnchor.bottom.rawValue ? .staysAtBottom : .staysAtTop)) }
    func remoteWatchesPublicData(_ on: Bool) { outbox.emit(.signal(on ? .watchesPublicData : .ignoresPublicData)) }
    func remoteLoaded() { outbox.emit(.signal(.loaded)) }
    func remoteStats(_ stats: SandboxStats) { outbox.emit(.stats(SandboxRemoteCoding.encode(stats: stats))) }
    func remoteDied(_ reason: String) { outbox.emit(.died(reason)) }
    func remoteDisconnected() {}

    private static func encode(_ canvas: [Int: WidgetCanvasBatch]) -> Data? { canvas.isEmpty ? nil : SandboxRemoteCoding.encode(canvas: canvas) }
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
