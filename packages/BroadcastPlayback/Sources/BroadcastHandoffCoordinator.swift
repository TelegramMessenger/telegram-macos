import TelegramRust

public final class BroadcastHandoffCoordinator {
    public enum Mode: UInt8 {
        case none, rtc, broadcast
    }

    public struct NetworkState: Equatable {
        public var isConnected: Bool
        public var isTransitioningFromBroadcastToRtc: Bool
        public var mode: Mode

        public init(isConnected: Bool, isTransitioningFromBroadcastToRtc: Bool, mode: Mode) {
            self.isConnected = isConnected
            self.isTransitioningFromBroadcastToRtc = isTransitioningFromBroadcastToRtc
            self.mode = mode
        }
    }

    private enum Step: UInt64 { case mode, rtc, tick, stop }

    private let schedule: (Double, @escaping () -> Void) -> BroadcastCancellable
    private var tick: BroadcastCancellable?
    private var state = TelegramBroadcastHandoff()

    public var networkStateUpdated: ((NetworkState) -> Void)?
    public var broadcastPlayingUpdated: ((Bool) -> Void)?
    public private(set) var networkState = NetworkState(isConnected: false, isTransitioningFromBroadcastToRtc: false, mode: .none)
    public private(set) var isBroadcastPlaying = false

    public init(schedule: @escaping (Double, @escaping () -> Void) -> BroadcastCancellable) {
        self.schedule = schedule
        self.scheduleTick(after: 0.0)
    }

    public func setMode(_ mode: Mode, keepBroadcastIfWasEnabled: Bool) {
        self.take(.mode, mode.rawValue, keeps: keepBroadcastIfWasEnabled)
    }

    public func setRtcConnected(_ isConnected: Bool) { self.take(.rtc, isConnected ? 1 : 0) }

    public func stop() {
        self.tick?.cancel()
        self.tick = nil
        self.take(.stop)
    }

    private func scheduleTick(after delay: Double) {
        self.tick = self.schedule(delay, { [weak self] in
            guard let self else { return }
            if self.state.is_tick_due != 0 { self.take(.tick) }
            if self.state.is_stopped == 0 { self.scheduleTick(after: 0.5) }
        })
    }

    private func take(_ step: Step, _ value: UInt8 = 0, keeps: Bool = false) {
        var old = self.state, new = old
        let size = MemoryLayout<TelegramBroadcastHandoff>.size
        let status = telegram_broadcast_handoff(step.rawValue | UInt64(value) << 8 | (keeps ? 1 << 16 : 0), &old, size, &new, size)
        precondition(status == TELEGRAM_RUST_DONE)
        self.state = new
        let isPlaying = new.is_playing != 0
        if isPlaying != self.isBroadcastPlaying {
            self.isBroadcastPlaying = isPlaying
            self.broadcastPlayingUpdated?(isPlaying)
        }
        guard new.is_updated != 0 else { return }
        let network = NetworkState(isConnected: self.state.is_connected != 0, isTransitioningFromBroadcastToRtc: self.state.is_transitioning != 0,
                                   mode: Mode(rawValue: self.state.mode) ?? .none)
        if network != self.networkState {
            self.networkState = network
            self.networkStateUpdated?(network)
        }
    }
}
