import WidgetRenderContract

public struct WidgetFramePacing {
    public enum Step: Equatable {
        case render
        case wait(until: Double)
    }

    public static let retryDelay: Double = 0.004
    static let ambientFrameRate = 60
    static let interactiveWindow: Double = 1
    static let firstTilesLimit: Double = 1
    static let shownTilesLimit: Double = 0.3
    static let blockedLimit: Double = 0.025

    public private(set) var produced = false
    private var interval = 1.0 / Double(WidgetFramePacing.ambientFrameRate)
    private var lastFrame: Double = 0
    private var lastInput: Double = 0
    private var blockedSince: Double?
    private var tilesAwaited: (since: Double, limit: Double)?

    public init(now: Double) {
        tilesAwaited = (now, Self.firstTilesLimit)
    }

    public mutating func receiveInput(now: Double) {
        lastInput = now
    }

    public mutating func shown(now: Double) {
        if produced {
            tilesAwaited = (now, Self.shownTilesLimit)
        }
    }

    public mutating func surfacesReplaced() {
        produced = false
    }

    public mutating func frameProduced() {
        produced = true
    }

    public mutating func step(now: Double, displayRate: Int, isPrepared: @autoclosure () -> Bool) -> Step {
        let display = min(240, max(30, displayRate))
        let rate = now - lastInput < Self.interactiveWindow ? display : min(display, Self.ambientFrameRate)
        interval = 1.0 / Double(rate)
        if let awaited = tilesAwaited {
            guard isPrepared() || now - awaited.since > awaited.limit else {
                return .wait(until: now + Self.retryDelay * 2)
            }
            tilesAwaited = nil
        }
        if produced, now - lastFrame < interval * 0.9 {
            return .wait(until: lastFrame + interval)
        }
        return .render
    }

    public mutating func rendered(now: Double) {
        blockedSince = nil
        lastFrame = max(lastFrame + interval, now - interval)
    }

    public mutating func unblocked() {
        blockedSince = nil
    }

    public mutating func blocked(now: Double, slots: Int) -> Bool {
        let since = blockedSince ?? now
        blockedSince = since
        return slots < WidgetRenderLimits.initialSlots || now - since > max(interval * 3, Self.blockedLimit)
    }
}
