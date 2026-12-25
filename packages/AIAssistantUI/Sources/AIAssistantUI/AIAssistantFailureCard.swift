import Foundation
import ChatModeTypes
import InputDataUI
import LocalAgent
import LoomCore
import LoomUI
import TelegramContext

final class AIAssistantFailureCard: ChatEmbeddedCard, AssistantFailureRules {
    static let screenId = "ai.failure.card"
    static let continueCommand = "/continue"

    typealias Action = AssistantFailureAction
    typealias RetryCommand = AssistantRetryCommand
    typealias Facts = AssistantFailureFacts<LocalAgentTurnFailure>

    private(set) var facts: Facts
    private(set) var revision = 0
    private var stateRevision = 0
    private weak var context: (any AccountContextProtocol)?
    private var screen: LoomEmbeddedScreen?
    private let lock = NSLock()
    private var heights: [CGFloat: CGFloat] = [:]
    private static let fallbackHeight: CGFloat = 94
    var onAction: (() -> Void)?
    var onResize: (() -> Void)?

    init(facts: Facts, context: (any AccountContextProtocol)?) {
        self.facts = facts
        self.context = context
    }

    var state: Value { Self.state(facts, revision: stateRevision) }

    static func state(_ facts: Facts, revision: Int) -> Value {
        .record([
            "summary": .string(facts.failure.summary),
            "details": .string(facts.failure.details),
            "completed": .int(facts.failure.completed),
            "canContinue": .bool(facts.failure.canContinue),
            "canRetry": .bool(facts.canRetry),
            "spent": .bool(facts.spent),
            "running": .bool(facts.running),
            "revision": .int(revision),
        ])
    }

    func update(_ facts: Facts, force: Bool = false) {
        guard force || facts != self.facts else { return }
        self.facts = facts
        stateRevision += 1
        guard let view = screen?.view else { return }
        view.runtime.set("card", state)
        view.updateNow()
    }

    func estimatedHeight(for width: CGFloat) -> CGFloat {
        lock.lock()
        defer { lock.unlock() }
        return heights[width] ?? Self.fallbackHeight
    }

    func measure(width: CGFloat) -> CGFloat {
        guard let view = makeScreen(width: width)?.view else { return estimatedHeight(for: width) }
        let size = view.layoutEngine.size(view.runtime.root, CGSize(width: width, height: .infinity))
        let height = size.height.isFinite ? ceil(size.height) : estimatedHeight(for: width)
        lock.lock()
        heights[width] = height
        lock.unlock()
        return height
    }

    func view(width: CGFloat) -> LoomView? {
        makeScreen(width: width)?.view
    }

    private func resized() {
        screen?.view.updateNow()
        lock.lock()
        let widths = Array(heights.keys)
        lock.unlock()
        for width in widths {
            _ = measure(width: width)
        }
        revision += 1
        onResize?()
    }

    private func makeScreen(width: CGFloat) -> LoomEmbeddedScreen? {
        if let screen { return screen }
        guard Thread.isMainThread, let context, let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: Self.screenId, bundle: .module), environment: environment, account: context,
                                              frame: CGRect(x: 0, y: 0, width: width, height: estimatedHeight(for: width)), state: ["card": state], prefetchImages: false) else {
            return nil
        }
        screen.onEvent = { [weak self] name, _ in
            switch name {
            case "action":
                DispatchQueue.main.async { self?.onAction?() }
            case "resize":
                DispatchQueue.main.async { self?.resized() }
            default:
                break
            }
        }
        self.screen = screen
        return screen
    }
}
