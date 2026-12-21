import Foundation
import ChatCore
import InputDataUI
import LoomCore

final class ChatHeaderPanelHeights: LoomRuntimeDelegate {
    private static var cached: (metrics: Value, heights: ChatHeaderPanelHeights)?

    static var current: ChatHeaderPanelHeights {
        let metrics = LoomSkinHost.chatMetrics(for: "chat.header.stack")
        if let cached, cached.metrics == metrics { return cached.heights }
        let heights = ChatHeaderPanelHeights(metrics: metrics)
        cached = (metrics, heights)
        return heights
    }

    private static let document: Document? = {
        guard let url = ChatCoreBundle.bundle.url(forResource: "chat.header.stack", withExtension: "loomb", subdirectory: "Loom"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? Document(data: data, limits: .bundled)
    }()

    private let runtime = ChatHeaderPanelHeights.document.map { LoomRuntime(document: $0, trust: .app) }
    private var sizes = LoomRecord()
    private var result = LoomRecord()

    private init(metrics: Value) {
        sizes = request("panelHeights", ["stripMetrics": metrics])
    }

    func request(_ event: String, _ fields: LoomRecord) -> LoomRecord {
        result = [:]
        runtime?.delegate = self
        _ = runtime?.handle(event, [.record(fields)])
        runtime?.delegate = nil
        defer { result = [:] }
        return result
    }

    func size(_ kind: String) -> CGFloat {
        CGFloat(sizes[kind]?.asFiniteDouble ?? 0)
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        if name == "headerResult", case let .record(record)? = args.first {
            result = record
        }
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    func loomRuntimeWillScheduleActions(_: LoomRuntime) {}
}
