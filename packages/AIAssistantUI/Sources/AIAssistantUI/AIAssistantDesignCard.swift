import Foundation
import ChatModeTypes
import InputDataUI
import LocalAgent
import LoomApp
import LoomUI
import TelegramContext

protocol AssistantEmbeddedCard: ChatEmbeddedCard {
    var heightLock: NSLock { get }
    var heights: [CGFloat: CGFloat] { get set }
    var fallbackHeight: CGFloat { get }
    static var screenId: String { get }
    var context: (any AccountContextProtocol)? { get }
    var screen: LoomEmbeddedScreen? { get set }
    var state: Value { get }
    func receive(_ name: String, _ arguments: [Value])
}

extension AssistantEmbeddedCard {
    func estimatedHeight(for width: CGFloat) -> CGFloat {
        heightLock.lock()
        defer { heightLock.unlock() }
        return heights[width] ?? fallbackHeight
    }

    func measure(width: CGFloat) -> CGFloat {
        guard let view = view(width: width) else { return estimatedHeight(for: width) }
        let size = view.measurePage(in: CGSize(width: width, height: .infinity))
        let height = size.height.isFinite ? ceil(size.height) : estimatedHeight(for: width)
        heightLock.lock()
        heights[width] = height
        heightLock.unlock()
        return height
    }

    func makeScreen(width: CGFloat) -> LoomEmbeddedScreen? {
        if let screen { return screen }
        guard Thread.isMainThread, let context, let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: Self.screenId, bundle: .module), environment: environment, account: context,
                                              frame: CGRect(x: 0, y: 0, width: width, height: estimatedHeight(for: width)), state: ["card": state], prefetchImages: false) else { return nil }
        screen.onEvent = { [weak self] in self?.receive($0, $1) }
        self.screen = screen
        return screen
    }

    func showState() {
        screen?.set("card", state)
        screen?.platformView.updateNow()
    }

    func view(width: CGFloat) -> (any LoomPageView)? {
        makeScreen(width: width)?.platformView
    }
}

final class AIAssistantDesignCard: AssistantEmbeddedCard {
    static let screenId = "ai.design.card"
    static let historyScreenId = "ai.design.history"
    static let moves: Set<String> = ["loom_undo", "loom_redo", "loom_goto", "loom_revert_screen"]

    private(set) var design: AIAssistantRecord.Design
    private(set) var error = ""
    private(set) var revision = 0
    private(set) weak var context: (any AccountContextProtocol)?
    var screen: LoomEmbeddedScreen?
    let heightLock = NSLock()
    var heights: [CGFloat: CGFloat] = [:]
    var fallbackHeight: CGFloat { design.request.isEmpty && design.summary.isEmpty ? 92 : 112 }
    var onAction: ((String) -> Void)?

    init(design: AIAssistantRecord.Design, context: (any AccountContextProtocol)?) {
        self.design = design
        self.context = context
    }

    var state: Value {
        .record([
            "screen": .string(design.screen),
            "title": .string(design.title),
            "request": .string(design.request),
            "summary": .string(design.summary),
            "version": .int(design.version),
            "versions": .int(design.versions),
            "canUndo": .bool(design.canUndo),
            "canRedo": .bool(design.canRedo),
            "error": .string(error),
            "revision": .int(revision),
        ])
    }

    func update(_ design: AIAssistantRecord.Design, error: String = "", force: Bool = false) {
        guard force || design != self.design || error != self.error else { return }
        self.design = design
        self.error = error
        revision += 1
        heightLock.lock()
        heights.removeAll()
        heightLock.unlock()
        showState()
    }

    func handleKey(_ name: String) -> Bool {
        guard let screen, screen.platformView.window != nil else { return false }
        let handled = screen.handle(name)
        screen.platformView.updateNow()
        return handled
    }

    func receive(_ name: String, _ arguments: [Value]) {
        if name == "action", let action = arguments.first?.asString { onAction?(action) }
    }

    static func design(from change: LocalAgentLoomChange, title: String, summary: String) -> AIAssistantRecord.Design {
        var design = AIAssistantRecord.Design(screen: change.id, title: title, request: change.request, summary: summary, version: 0, versions: 1, canUndo: false, canRedo: false)
        design.update(from: change.result)
        return design
    }

    static func historyState(_ report: [String: Any], title: String) -> Value {
        let formatter = ISO8601DateFormatter()
        let versions = (report["versions"] as? [[String: Any]] ?? []).map { entry -> Value in
            let date = (entry["date"] as? String).flatMap { formatter.date(from: $0) }.map { Int($0.timeIntervalSince1970) } ?? 0
            return .record([
                "version": .int((entry["version"] as? NSNumber)?.intValue ?? 0),
                "request": .string(entry["request"] as? String ?? ""),
                "summary": .string(entry["summary"] as? String ?? ""),
                "date": .int(date),
            ])
        }
        return .record(["title": .string(title), "current": .int((report["current"] as? NSNumber)?.intValue ?? 0), "versions": .list(versions)])
    }

    static func action(_ name: String, screen: String) -> (action: String, params: [String: Any])? {
        switch name {
        case "undo": return ("loom_undo", ["id": screen])
        case "redo": return ("loom_redo", ["id": screen])
        case "original": return ("loom_goto", ["id": screen, "version": 0])
        default: return nil
        }
    }
}
