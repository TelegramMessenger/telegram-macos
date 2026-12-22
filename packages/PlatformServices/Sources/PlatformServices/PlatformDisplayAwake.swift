public final class PlatformDisplayAwake {
    private let acquire: () -> PlatformObservation?
    private var request: PlatformObservation?

    public convenience init(reason: String) {
        self.init { Platform.current.application.keepDisplayAwake(reason: reason) }
    }

    init(acquire: @escaping () -> PlatformObservation?) {
        self.acquire = acquire
    }

    var isHeld: Bool { request != nil }

    public func hold(_ awake: Bool) {
        if awake {
            if request == nil { request = acquire() }
        } else {
            request?.cancel()
            request = nil
        }
    }

    deinit {
        request?.cancel()
    }
}
