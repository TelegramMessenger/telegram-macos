import Dispatch
import Foundation
#if os(Windows)
import WinSDK
#endif

public final class PlatformTimer {
    public static func runLoop(after delay: TimeInterval, repeats: Bool, block: @escaping @Sendable (Timer) -> Void) -> Timer {
        Timer(fire: Date(timeIntervalSinceNow: delay), interval: delay, repeats: repeats, block: block)
    }

    private static let longest = 1_000_000_000.0
    private static let shortest = 0.001

    private let lock = NSLock()
    private let leeway: DispatchTimeInterval
    private let timer: DispatchSourceTimer
    private var action: () -> Void = {}
    private var plan: (due: TimeInterval, interval: TimeInterval?)?
    #if os(Windows)
    private var alarm: WindowsAlarm?
    #endif

    public init(queue: DispatchQueue, leeway: DispatchTimeInterval = .milliseconds(1)) {
        self.leeway = leeway
        timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in self?.ring() }
        timer.resume()
        #if os(Windows)
        alarm = WindowsAlarm { [weak self] in
            queue.async { self?.ring() }
        }
        #endif
    }

    deinit {
        timer.cancel()
    }

    public var onFire: () -> Void {
        get { lock.withLock { action } }
        set { lock.withLock { action = newValue } }
    }

    public func schedule(after delay: TimeInterval, repeating interval: TimeInterval? = nil) {
        let delay = min(max(0, delay), Self.longest), interval = interval.map { min(max(Self.shortest, $0), Self.longest) }
        lock.withLock {
            plan = (PlatformClock.now + delay, interval)
            arm(after: delay)
        }
    }

    public func stop() {
        lock.withLock {
            plan = nil
            #if os(Windows)
            if let alarm { return alarm.clear() }
            #endif
            timer.schedule(deadline: .distantFuture)
        }
    }

    public static func onMain(after delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation {
        let timer = PlatformTimer(queue: .main)
        timer.onFire = action
        timer.schedule(after: delay)
        return PlatformBlockObservation { timer.stop() }
    }

    private func arm(after delay: TimeInterval) {
        #if os(Windows)
        if let alarm { return alarm.set(after: delay) }
        #endif
        timer.schedule(deadline: .now() + delay, leeway: leeway)
    }

    private func ring() {
        let action: (() -> Void)? = lock.withLock {
            guard let (due, interval) = plan else { return nil }
            let now = PlatformClock.now
            guard now >= due else {
                arm(after: due - now)
                return nil
            }
            plan = interval.map { (due + (((now - due) / $0).rounded(.down) + 1) * $0, $0) }
            if let plan { arm(after: plan.due - now) }
            return self.action
        }
        action?()
    }
}

#if os(Windows)
private final class WindowsAlarm {
    private final class Bell {
        let ring: () -> Void
        init(_ ring: @escaping () -> Void) { self.ring = ring }
    }

    private let handle: HANDLE
    private let wait: PTP_WAIT
    private let bell: Bell

    init?(_ ring: @escaping () -> Void) {
        let access = DWORD(TIMER_MODIFY_STATE | SYNCHRONIZE), bell = Bell(ring)
        guard let handle = CreateWaitableTimerExW(nil, nil, DWORD(CREATE_WAITABLE_TIMER_HIGH_RESOLUTION), access) ?? CreateWaitableTimerExW(nil, nil, 0, access) else { return nil }
        guard let wait = CreateThreadpoolWait({ _, bell, _, _ in
            if let bell { Unmanaged<Bell>.fromOpaque(bell).takeUnretainedValue().ring() }
        }, Unmanaged.passUnretained(bell).toOpaque(), nil) else {
            CloseHandle(handle)
            return nil
        }
        (self.handle, self.wait, self.bell) = (handle, wait, bell)
    }

    deinit {
        SetThreadpoolWait(wait, nil, nil)
        WaitForThreadpoolWaitCallbacks(wait, true)
        CloseThreadpoolWait(wait)
        CloseHandle(handle)
    }

    func set(after delay: TimeInterval) {
        var due = LARGE_INTEGER()
        due.QuadPart = -max(1, Int64((delay * 10_000_000).rounded(.up)))
        SetWaitableTimer(handle, &due, 0, nil, nil, false)
        SetThreadpoolWait(wait, handle, nil)
    }

    func clear() {
        SetThreadpoolWait(wait, nil, nil)
        CancelWaitableTimer(handle)
    }
}
#endif
