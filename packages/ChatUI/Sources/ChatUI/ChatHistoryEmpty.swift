import ChatMessageContent
import LoomApp
import LoomUI
import PlatformServices

final class ChatHistoryEmpty {
    private enum State { case hidden, shown, leaving }
    private unowned let pins: ChatHistoryPins
    private var shown = false
    private var sent: Value = .null
    private var state: State = .hidden
    var card: (any ChatHistoryEmptyCard)? {
        didSet {
            oldValue?.changed = nil
            card?.changed = { [weak self] in self?.update() }
            if shown { show(true, animated: false) }
        }
    }

    init(_ pins: ChatHistoryPins) { self.pins = pins }

    private func facts(over view: any LoomPageView) -> Value { card?.facts(width: view.bounds.width, view: view) ?? .null }

    func show(_ shown: Bool, animated: Bool) {
        self.shown = shown
        guard let view = pins.view else { return }
        let kind = shown ? card?.kind : nil
        if kind == nil, state == .hidden || (state == .leaving && animated) { return }
        state = kind != nil ? .shown : animated ? .leaving : .hidden
        sent = kind == nil ? .null : facts(over: view)
        pins.send("historyEmpty", [kind.map(Value.string) ?? .null, sent, .bool(animated), .double(PlatformClock.now)], always: true)
    }

    func update() {
        guard shown, card != nil, let view = pins.view else { return }
        let next = facts(over: view)
        guard next != sent else { return }
        sent = next
        pins.send("emptyFacts", [next], always: true)
    }

    func perform(_ name: String, _ arguments: [Value]) -> Bool { pins.view.map { card?.perform(name, arguments, over: $0) == true } ?? false }
}
