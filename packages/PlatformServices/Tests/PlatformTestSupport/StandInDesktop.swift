import Foundation
import PlatformServices

public final class StandInDesktopHost: StandInApplicationHost, DesktopApplicationHost {
    public let native: AnyObject = NSObject()
    public var badge: String?
    public var state = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true)
    public private(set) var nativeHandler: ((PlatformWindowEvent) -> Void)?

    public init() {
        super.init()
        windows = [native]
    }

    override public func windowHit(at point: CGPoint) -> PlatformWindowHit? { nil }
    public func windowState(_ window: AnyObject) -> PlatformWindowState { window === native ? state : PlatformWindowState() }
    public func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        if window === native { nativeHandler = handler }
        return PlatformBlockObservation {}
    }
}

public final class StandInDesktopApplication: DesktopApplication, PlatformApplication {
    private var loop: () -> Void = {}

    public func running(_ body: () -> Void) {
        withoutActuallyEscaping(body) { body in
            loop = { [unowned self] in
                update(active: true, hidden: false)
                body()
            }
            run()
            loop = {}
        }
    }

    override public func runLoop() { loop() }
    public func activate(ignoringOtherApps: Bool) {}
    public func activateCooperatively() {}
    public func requestUserAttention(_ request: PlatformAttentionRequest) -> Int { 0 }
    public func keepDisplayAwake(reason: String) -> PlatformObservation? { nil }
}
