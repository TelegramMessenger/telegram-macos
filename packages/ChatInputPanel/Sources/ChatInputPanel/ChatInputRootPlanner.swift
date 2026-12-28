import Foundation
import LoomCore
import LoomUI

final class ChatInputRootPlanner {
    static let shared = ChatInputRootPlanner()

    private let language = ChatInputPlannerEnvironment()
    private lazy var standalone: LoomRule? = {
        guard let document = ChatInputDocumentKinds.document("chat.screen") else { return nil }
        let runtime = LoomRule(document: document, environment: language, libraries: .standard, trust: .app)
        runtime.onEmit = { [weak self] in self?.receive($0, $1) }
        return runtime
    }()
    private var result: LoomRecord?

    func invalidate() { geometry.removeAll() }

    func receive(_ name: String, _ args: [Value]) {
        if name == "composerResult", case let .record(record)? = args.first { result = record }
    }

    private struct CachedPlan {
        weak var runtime: AnyObject?
        let args: [Value]
        let fonts: Int?
        let output: LoomRecord
    }

    private var geometry: [String: CachedPlan] = [:]

    func resolve(_ name: String, _ args: [Value], document: ChatInputDocumentHost?, theme: LoomTheme? = nil, cache: Bool = true) -> LoomRecord {
        let hosted = document?.planningRuntime
        guard let runtime = (hosted as AnyObject?) ?? standalone else { return LoomRecord() }
        if cache, let last = geometry[name], last.runtime === runtime, last.args == args, last.fonts == theme?.identity { return last.output }
        language.theme = theme
        result = nil
        if hosted?.handle(name, args, directInput: false) != true { standalone?.handle(name, args) }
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
}

extension LoomRecord {
    func inputFrame(_ key: String) -> NSRect { ChatInputRootPlanner.rect(self[key]) ?? .zero }
    func length(_ key: String) -> CGFloat { CGFloat(self[key]?.asDouble ?? 0) }
}
