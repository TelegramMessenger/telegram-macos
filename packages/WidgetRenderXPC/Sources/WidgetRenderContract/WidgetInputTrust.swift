public struct WidgetInputTrust {
    public enum Verdict: Equatable {
        case deliver
        case deliverUntrusted
        case drop
    }

    private struct Press {
        var time: Double
        var position = -1
        var gestured = false
    }

    public static let window: Double = 1
    private static let activationOrder = ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "dblclick"]

    private var lastInput = -Double.infinity
    private var lastPress = -Double.infinity
    private var menuGrant = -Double.infinity
    private var press: Press?

    public init() {}

    public mutating func receive(_ kind: WidgetRemoteInput.Kind, now: Double) {
        lastInput = now
        switch kind {
        case .down:
            lastPress = now
            press = Press(time: now)
        case .drag, .up:
            lastPress = now
            press?.time = now
        case .move, .exit, .scroll:
            break
        }
    }

    public mutating func receiveKeys(now: Double) {
        lastInput = now
        lastPress = now
    }

    public mutating func grantMenu(now: Double) {
        menuGrant = now
    }

    public mutating func revokeMenuGrant() {
        menuGrant = -.infinity
    }

    public func allowsMenu(now: Double) -> Bool {
        return now - lastPress <= Self.window
    }

    public mutating func admit(type: String?, eventType: String?, trusted: Bool, now: Double) -> Verdict {
        let pressed = press.map { now - $0.time <= Self.window } ?? false
        if type == "gesture" {
            guard pressed, let current = press, !current.gestured, current.position < 0 else {
                return .drop
            }
            press?.gestured = true
            return .deliver
        }
        guard type == "event" else {
            return .deliver
        }
        if let eventType, let position = Self.activationOrder.firstIndex(of: eventType) {
            let followsClick = eventType != "dblclick" || press?.position == position - 1
            if pressed, trusted, followsClick, let current = press, position > current.position {
                press?.position = position
                return .deliver
            }
            if eventType == "pointerdown" {
                return .drop
            }
            return trusted ? .deliverUntrusted : .deliver
        }
        if eventType == "contextmenu" {
            guard now - menuGrant <= Self.window else {
                return .drop
            }
            revokeMenuGrant()
            return .deliver
        }
        guard trusted, now - lastPress > Self.window else {
            return .deliver
        }
        return now - lastInput <= Self.window ? .deliverUntrusted : .drop
    }
}
