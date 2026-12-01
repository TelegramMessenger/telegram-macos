import Darwin
import Dispatch

public enum DictationHIDClock: String, Sendable {
    case machTicks = "mach"
    case nanoseconds = "nanos"
    case arrival
}

public enum DictationClock {
    public static let millisecond: UInt64 = 1_000_000
    public static let second: UInt64 = 1_000_000_000
    public static let recentHIDWindow: UInt64 = 5 * second

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    public static func now() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    public static func milliseconds(_ value: UInt64) -> UInt64 {
        value * millisecond
    }

    public static func nanoseconds(machTicks ticks: UInt64) -> UInt64 {
        scale(ticks, by: UInt64(timebase.numer), over: UInt64(timebase.denom))
    }

    public static func machTicks(nanoseconds: UInt64) -> UInt64 {
        scale(nanoseconds, by: UInt64(timebase.denom), over: UInt64(timebase.numer))
    }

    public static func nanoseconds(hostTime: UInt64) -> UInt64 {
        nanoseconds(machTicks: hostTime)
    }

    static func scale(_ value: UInt64, by numerator: UInt64, over denominator: UInt64) -> UInt64 {
        guard numerator != denominator, denominator != 0 else {
            return value
        }
        let product = value.multipliedFullWidth(by: numerator)
        guard product.high < denominator else {
            return UInt64.max
        }
        return denominator.dividingFullWidth(product).quotient
    }

    public static func hidInstant(raw: UInt64, now: UInt64) -> (at: UInt64, clock: DictationHIDClock) {
        for (at, clock) in [(nanoseconds(machTicks: raw), DictationHIDClock.machTicks), (raw, .nanoseconds)] {
            if let age = elapsed(now, since: at), age <= recentHIDWindow {
                return (at, clock)
            }
        }
        return (now, .arrival)
    }

    public static func elapsed(_ time: UInt64, since start: UInt64) -> UInt64? {
        time >= start ? time - start : nil
    }

    public static func saturating(_ time: UInt64, since start: UInt64) -> UInt64 {
        time >= start ? time - start : 0
    }

    public static func dispatchTime(_ nanoseconds: UInt64) -> DispatchTime {
        DispatchTime(uptimeNanoseconds: nanoseconds)
    }
}
