import Foundation
import ChatModeTypes
import InputDataUI
import LocalAgent
import LoomApp
import TelegramContext

final class AIAssistantFailureCard: AssistantEmbeddedCard, AssistantFailureRules {
    static let screenId = "ai.failure.card"
    static let continueCommand = "/continue"

    typealias Action = AssistantFailureAction
    typealias RetryCommand = AssistantRetryCommand
    typealias Facts = AssistantFailureFacts<LocalAgentTurnFailure>

    private(set) var facts: Facts
    private(set) var revision = 0
    private var stateRevision = 0
    private(set) weak var context: (any AccountContextProtocol)?
    var screen: LoomEmbeddedScreen?
    let heightLock = NSLock()
    var heights: [CGFloat: CGFloat] = [:]
    var fallbackHeight: CGFloat { 94 }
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
        showState()
    }

    private func resized() {
        screen?.platformView.updateNow()
        heightLock.lock()
        let widths = Array(heights.keys)
        heightLock.unlock()
        for width in widths {
            _ = measure(width: width)
        }
        revision += 1
        onResize?()
    }

    func receive(_ name: String, _ arguments: [Value]) {
        guard name == "action" || name == "resize" else { return }
        DispatchQueue.main.async { [weak self] in name == "action" ? self?.onAction?() : self?.resized() }
    }
}
