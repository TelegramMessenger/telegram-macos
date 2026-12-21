import Foundation
import LoomCore
import LoomUI

final class ChatInputRootPlanner: LoomRuntimeDelegate {
    static let shared = ChatInputRootPlanner()

    private let language = ChatInputPlannerEnvironment()
    private lazy var standalone: LoomRuntime? = {
        guard let document = ChatInputDocumentKinds.document("chat.input") else { return nil }
        let runtime = LoomRuntime(document: document, trust: .app)
        runtime.environment = language
        runtime.delegate = self
        return runtime
    }()
    private var result: LoomRecord?
    private var recent: [(document: Document, input: Value, frames: LoomRecord)] = []

    func invalidate() {
        geometry.removeAll()
        recent.removeAll()
    }

    func receive(_ name: String, _ args: [Value]) {
        if name == "screenResult", case let .record(record)? = args.first { result = record }
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { receive(name, args) }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    func loomRuntimeWillScheduleActions(_: LoomRuntime) {}

    private struct CachedPlan {
        weak var runtime: LoomRuntime?
        let args: [Value]
        let fonts: Int?
        let output: LoomRecord
    }

    private var geometry: [String: CachedPlan] = [:]

    func resolve(_ name: String, _ args: [Value], document: ChatInputDocumentHost?, theme: LoomTheme? = nil, cache: Bool = true) -> LoomRecord {
        guard let runtime = document?.planningRuntime ?? standalone else { return LoomRecord() }
        if cache, let last = geometry[name], last.runtime === runtime, last.args == args, last.fonts == theme?.identity { return last.output }
        language.theme = theme
        result = nil
        if !runtime.handle(name, args), runtime !== standalone { standalone?.handle(name, args) }
        guard let output = result else { return LoomRecord() }
        result = nil
        if cache { geometry[name] = CachedPlan(runtime: runtime, args: args, fonts: theme?.identity, output: output) }
        return output
    }

    static func rectValue(_ rect: NSRect) -> Value { [loomD(rect.origin.x), loomD(rect.origin.y), loomD(rect.width), loomD(rect.height)] }

    static func rect(_ value: Value?) -> NSRect? {
        guard case let .list(v)? = value, v.count == 4, let x = v[0].asDouble, let y = v[1].asDouble,
              let w = v[2].asDouble, let h = v[3].asDouble else { return nil }
        return NSRect(x: x, y: y, width: w, height: h)
    }

    func root(_ input: Value, document: ChatInputDocumentHost?) -> LoomRecord {
        guard let runtime = document?.planningRuntime ?? standalone else { return [:] }
        if let index = recent.firstIndex(where: { $0.input == input && $0.document == runtime.document }) {
            if index > 0 { recent.insert(recent.remove(at: index), at: 0) }
            return recent[0].frames
        }
        let result = resolve("root", [input], document: document, cache: false)
        if result["field"] != nil {
            recent.insert((runtime.document, input, result), at: 0)
            if recent.count > 8 { recent.removeLast() }
        }
        return result
    }
}

extension LoomRecord {
    func inputFrame(_ key: String) -> NSRect { ChatInputRootPlanner.rect(self[key]) ?? .zero }
}
