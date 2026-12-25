import Foundation
import IsolatedProcess
import PlatformServices
import WidgetRenderContract

private final class ProbeService: WidgetRenderServiceXPC {
    private let client: WidgetRenderClientChannel

    init(_ client: WidgetRenderClientChannel) { self.client = client }

    func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) {
        if theme == "crash" { exit(1) }
        guard theme != "silent" else { return }
        reply(nil)
        client.diag("probe", detail: "open")
    }

    func prewarm(width: Double, scale: Double) {}
    func load() {}
    func send(_ json: String) {}
    func setTheme(_ theme: String) {}
    func setVisible(_ visible: Bool) {}
    func setSize(width: Double, height: Double, scale: Double) {}
    func setViewport(top: Double, height: Double) {}
    func update(settings: Data) {}
    func input(_ event: Data) {}
    func ask(_ request: Data, reply: @escaping (Data) -> Void) { reply(Data()) }
    func shown(frame: Int) {}
    func destroy() {}
}

ProcessIsolatedHelper.run(WidgetServiceHelper.helper, channels: WidgetServiceHelper.host { role, channel in
    guard role == .renderer else { return nil }
    let service = ProbeService(WidgetRenderClientChannel(channel))
    return IsolatedChannel.Handlers(onMessage: { _ = WidgetRenderChannel.receive($0, for: service) }, onEnd: {})
}) { _, _ in .failure(.malformedInput) }
