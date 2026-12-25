import ChatMessageContent
import LoomCore
import LoomUI
import PlatformServices

final class ChatHistoryEmpty {
    private unowned let pins: ChatHistoryPins
    private var shown = false
    private var sent: Value = .null
    var card: (any ChatHistoryEmptyCard)? {
        didSet {
            oldValue?.changed = nil
            card?.changed = { [weak self] in self?.update() }
            if shown { show(true, animated: false) }
        }
    }

    init(_ pins: ChatHistoryPins) { self.pins = pins }

    private func facts(over view: LoomView) -> Value {
        card?.facts(width: view.bounds.width, view: view) ?? .null
    }

    func show(_ shown: Bool, animated: Bool) {
        self.shown = shown
        guard let view = pins.view else { return }
        let kind = shown ? card?.kind : nil
        sent = kind == nil ? .null : facts(over: view)
        send("historyEmpty", [kind.map(Value.string) ?? .null, sent, .bool(animated), .double(PlatformClock.now)])
    }

    func update() {
        guard shown, card != nil, let view = pins.view else { return }
        let next = facts(over: view)
        guard next != sent else { return }
        sent = next
        send("emptyFacts", [next])
    }

    private func send(_ name: String, _ arguments: [Value]) {
        guard let view = pins.view else { return }
        view.runtime.handle(name, arguments)
        if !view.isUpdating { view.updateNow() }
    }

    func perform(_ name: String, _ arguments: [Value]) -> Bool {
        guard let view = pins.view else { return false }
        return card?.perform(name, arguments, over: view) == true
    }
}
