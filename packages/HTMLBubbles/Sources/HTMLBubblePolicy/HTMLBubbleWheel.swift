package final class HTMLBubbleWheel<Event> {
    private var pending: [Event] = []
    private weak var target: AnyObject?
    private var forwarding = false

    package init() {}

    package func reset() {
        pending.removeAll()
        target = nil
    }

    package func route(_ event: Event, single: Bool, starts: Bool, enabled: Bool, inside: @autoclosure () -> Bool,
                       decide: () -> String?, horizontalTarget: () -> AnyObject?, deliver: (Event, AnyObject?) -> Void) {
        let continuing = !single && !starts && (target != nil || !pending.isEmpty)
        guard !forwarding, enabled, inside() || continuing else {
            deliver(event, nil)
            return
        }
        func forward(_ event: Event, to target: AnyObject?) {
            guard let target else { return deliver(event, nil) }
            forwarding = true
            deliver(event, target)
            forwarding = false
        }
        let route = decide()
        if route == "continue" {
            forward(event, to: target)
        } else if route == "wait" {
            pending.append(event)
        } else {
            let destination = route == "horizontal" ? horizontalTarget() : nil
            if single {
                forward(event, to: destination)
                return
            }
            target = destination
            let queued = pending
            pending = []
            for item in queued { forward(item, to: target) }
            forward(event, to: target)
        }
    }
}
