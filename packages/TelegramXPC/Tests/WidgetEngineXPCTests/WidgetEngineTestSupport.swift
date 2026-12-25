import XCTest
import PlatformServices
import WidgetEngineContract
import WidgetRenderContract
import WidgetSandbox
import WidgetSandboxProtocol
@testable import WidgetEngineXPC

func pumpMain(_ seconds: TimeInterval = 5, until condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
}

final class TestRendererProbe: Renderer {
    let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
    var onMessage: ((String) -> Void)?, onDiag: ((String, String) -> Void)?
    var ready = true, answerQueries = true, log = "", queries = 0, renderAcknowledgements = 0
    func load() { if ready { onMessage?("{\"type\":\"ready\"}") } }
    func send(_ json: String) {
        log += json
        if json.contains("\"qid\":-1") { renderAcknowledgements += 1 }
        guard answerQueries, let msg = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              msg["type"] as? String == "query", let id = msg["qid"] as? Int else { return }
        queries += 1
        onMessage?("{\"type\":\"result\",\"qid\":\(id),\"result\":{\"x\":0,\"y\":0,\"width\":100,\"height\":20,\"offsetHeight\":20}}")
    }
    func setTheme(_ theme: String) {}
    func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }
    func destroy() {}
}

final class WidgetEngineRig {
    let helpers = HeadlessIsolatedHelpers()
    let channels: IsolatedChannels
    var holdsPriority: Bool { helpers.holdsPriority(WidgetServiceHelper.name) }
    var launches: Int { helpers.launchCount(of: WidgetServiceHelper.name) }

    init(_ accept: @escaping (WidgetServiceRole, IsolatedChannel) -> IsolatedChannel.Handlers?) {
        let service = IsolatedTransport(helper: WidgetServiceHelper.helper, backend: helpers)
        channels = WidgetServiceHelper.channels { service }
        helpers.handleChannels(WidgetServiceHelper.name) { WidgetServiceHelper.host(accept: accept) }
    }

    func crash() { helpers.crash(WidgetServiceHelper.name) }
}

func connectWidgetEngine(_ rig: WidgetEngineRig, recovery: WidgetEngineRecovery, openTimeout: TimeInterval = WidgetEngineXPCChannel.openTimeout) {
    let channels = rig.channels
    SandboxEngine.remoteChannelFactory = {
        let channel = WidgetEngineXPCChannel(channels: channels, features: $0, backend: $1, recovery: recovery)
        channel.openTimeout = openTimeout
        return channel
    }
}

func connectWidgetEngine(answering answer: @escaping (IsolatedChannel, IsolatedChannel.Message) -> Void, recovery: WidgetEngineRecovery) {
    connectWidgetEngine(WidgetEngineRig(answering: answer), recovery: recovery, openTimeout: 0.5)
}

extension WidgetEngineRig {
    convenience init(answering answer: @escaping (IsolatedChannel, IsolatedChannel.Message) -> Void) {
        self.init { _, channel in
            IsolatedChannel.Handlers(onMessage: { [weak channel] message in channel.map { answer($0, message) } }, onEnd: {})
        }
    }
}

final class StubWidgetEngine {
    private(set) lazy var rig = WidgetEngineRig { [weak self] _, channel in self?.accept(channel) }
    private let lock = NSLock()
    private var received: [WidgetEngineInput] = []
    var inputs: [WidgetEngineInput] { lock.withLock { received } }
    private var accepted: [IsolatedChannel] = [], ended: Set<UInt64> = [], heldPings: [(Data) -> Void] = []
    var answersPings = false, answersOperations = true
    var count: Int { lock.withLock { accepted.count } }

    func isEnded(_ index: Int) -> Bool { lock.withLock { index < accepted.count && ended.contains(accepted[index].id) } }
    func send(_ event: WidgetEngineEvent, to index: Int) {
        let encoded = event.encoded
        lock.withLock { accepted[index] }.send(encoded.kind, encoded.body)
    }

    private func accept(_ channel: IsolatedChannel) -> IsolatedChannel.Handlers {
        lock.withLock { accepted.append(channel) }
        return IsolatedChannel.Handlers(onMessage: { [weak self] in self?.receive($0) }, onEnd: { [weak self] in
            guard let self else { return }
            self.lock.withLock { _ = self.ended.insert(channel.id) }
        })
    }

    private func receive(_ message: IsolatedChannel.Message) {
        WidgetEngineWire.input(message.body).map { input in lock.withLock { received.append(input) } }
        guard let reply = message.reply else { return }
        if message.kind == WidgetEngineWire.ping {
            return answersPings ? reply(Data()) : lock.withLock { heldPings.append(reply) }
        }
        switch WidgetEngineWire.input(message.body) {
        case .open: reply(WidgetEngineWire.encode(text: nil))
        case .call(_, .morph): if answersOperations { reply(WidgetEngineWire.encode(flag: false)) }
        case .call(_, .evaluate): if answersOperations { reply(WidgetEngineWire.encode(text: nil)) }
        default: break
        }
    }
}
