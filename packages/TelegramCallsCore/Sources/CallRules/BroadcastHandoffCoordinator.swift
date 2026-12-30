import TelegramRust

public protocol BroadcastCancellable: AnyObject {
    func cancel()
}

public final class BroadcastHandoffCoordinator {
    public enum Mode: UInt8 {
        case none
        case rtc
        case broadcast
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

    private let schedule: (Double, @escaping () -> Void) -> BroadcastCancellable
    private let clock = BroadcastClock()
    private var tick: BroadcastCancellable?
    private var pendingNetworkState: NetworkState?

    public var networkStateUpdated: ((NetworkState) -> Void)?
    public var broadcastPlayingUpdated: ((Bool) -> Void)?
    public private(set) var networkState = NetworkState(isConnected: false, isTransitioningFromBroadcastToRtc: false, mode: .none)
    public private(set) var isBroadcastPlaying = false

    public init(schedule: @escaping (Double, @escaping () -> Void) -> BroadcastCancellable) {
        self.schedule = schedule
        self.scheduleTick(after: 0.0)
    }

    public func setMode(_ mode: Mode, keepBroadcastIfWasEnabled: Bool) { self.take(TelegramBroadcastHandoffMode, mode.rawValue, keeps: keepBroadcastIfWasEnabled) }

    public func setRtcConnected(_ isConnected: Bool) { self.take(TelegramBroadcastHandoffRtc, isConnected ? 1 : 0) }

    public func stop() {
        self.tick?.cancel()
        self.tick = nil
        self.take(TelegramBroadcastHandoffStop)
    }

    private func scheduleTick(after delay: Double) {
        self.tick = self.schedule(delay, { [weak self] in
            self?.take(TelegramBroadcastHandoffTick)
            if self?.tick != nil { self?.scheduleTick(after: 0.5) }
        })
    }

    private func take(_ step: TelegramBroadcastHandoff, _ value: UInt8 = 0, keeps: Bool = false) {
        let changes = BroadcastClock.fill(TelegramBroadcastChanges()) { telegram_broadcast_handoff(self.clock.id, [step.rawValue, value, keeps ? 1 : 0], 3, &$0, $1) }
        if changes.has_state != 0 {
            self.pendingNetworkState = NetworkState(
                isConnected: changes.is_connected != 0,
                isTransitioningFromBroadcastToRtc: changes.is_transitioning != 0,
                mode: Mode(rawValue: changes.mode) ?? .none
            )
        }
        if changes.has_playing != 0 {
            self.isBroadcastPlaying = changes.is_playing != 0
            self.broadcastPlayingUpdated?(self.isBroadcastPlaying)
        }
        guard changes.has_state != 0, let state = self.pendingNetworkState else {
            return
        }
        self.pendingNetworkState = nil
        if state != self.networkState {
            self.networkState = state
            self.networkStateUpdated?(state)
        }
    }
}
