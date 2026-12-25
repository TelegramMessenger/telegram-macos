import AudioToolbox
import CoreAudio
import CoreMedia
import Foundation
import PlatformServices

public final class MacAudio: PlatformAudio {
    private let offline: Bool

    public init(offline: Bool = false) {
        self.offline = offline
    }

    public func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
        MacPCMOutput(format, speed: speed, gain: gain, source: source, offline: offline)
    }

    public func makeOutputClock() -> PlatformMediaClock {
        var device = AudioDeviceID()
        var address = MacOutputDeviceListeners.address
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        var clock: CMClock?
        CMAudioDeviceClockCreateFromAudioDeviceID(allocator: kCFAllocatorDefault, deviceID: device, clockOut: &clock)
        if clock == nil {
            CMAudioDeviceClockCreate(allocator: nil, deviceUID: nil, clockOut: &clock)
        }
        if let clock, let timebase = MacMediaClock(source: clock) {
            return timebase
        }
        return makeHostClock()
    }

    public func makeHostClock() -> PlatformMediaClock {
        MacMediaClock(source: CMClockGetHostTimeClock())!
    }

    public func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? {
        MacOutputDeviceListeners.observe(changed)
    }
}

final class MacMediaClock: PlatformMediaClock {
    private static let timescale: CMTimeScale = 7_056_000
    private let source: CMClock
    private let timebase: CMTimebase

    init?(source: CMClock) {
        var timebase: CMTimebase?
        if #available(macOS 12.0, *) {
            CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: source, timebaseOut: &timebase)
        } else {
            CMTimebaseCreateWithMasterClock(allocator: kCFAllocatorDefault, masterClock: source, timebaseOut: &timebase)
        }
        guard let timebase else { return nil }
        self.source = source
        self.timebase = timebase
    }

    #if LOOM_PORTABLE
    var nativeClock: AnyObject { self }
    #else
    var nativeClock: AnyObject { timebase }
    #endif
    var seconds: Double { CMTimebaseGetTime(timebase).seconds }
    var rate: Double { CMTimebaseGetRate(timebase) }

    func ticks(timescale: Int32) -> Int64? {
        let time = CMTimeConvertScale(CMTimebaseGetTime(timebase), timescale: timescale, method: .roundTowardZero)
        return time.isNumeric ? time.value : nil
    }

    func schedule(_ timer: DispatchSourceTimer, atSeconds seconds: Double) -> (() -> Void)? {
        guard let source = timer as? DispatchSource, CMTimebaseAddTimerDispatchSource(timebase, timerSource: source) == noErr else { return nil }
        let remove: () -> Void = { [timebase] in CMTimebaseRemoveTimerDispatchSource(timebase, timerSource: source) }
        guard CMTimebaseSetTimerDispatchSourceNextFireTime(timebase, timerSource: source, fireTime: CMTime(seconds: seconds, preferredTimescale: Self.timescale), flags: 0) == noErr else {
            remove()
            return nil
        }
        return remove
    }

    func setRate(_ rate: Double) -> Bool {
        CMTimebaseSetRate(timebase, rate: rate) == noErr
    }

    func setTime(_ seconds: Double) {
        CMTimebaseSetTime(timebase, time: CMTime(seconds: seconds, preferredTimescale: Self.timescale))
    }

    func setRate(_ rate: Double, anchoredAt seconds: Double) -> Bool {
        CMTimebaseSetRateAndAnchorTime(timebase, rate: rate, anchorTime: CMTime(seconds: seconds, preferredTimescale: Self.timescale),
                                       immediateMasterTime: CMClockGetTime(source))
        return true
    }
}

private enum MacOutputDeviceListeners {
    static var address: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMaster)
    }

    private static let lock = NSLock()
    private static var handlers: [Int: () -> Void] = [:]
    private static var next = 0

    private static let listener: AudioObjectPropertyListenerProc = { _, _, _, key in
        let handler = lock.withLock { handlers[Int(bitPattern: key)] }
        handler?()
        return noErr
    }

    static func observe(_ changed: @escaping () -> Void) -> PlatformObservation? {
        let id = lock.withLock { () -> Int in
            next += 1
            handlers[next] = changed
            return next
        }
        let key = UnsafeMutableRawPointer(bitPattern: id)
        var address = address
        guard AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &address, listener, key) == noErr else {
            lock.withLock { handlers[id] = nil }
            return nil
        }
        return PlatformBlockObservation {
            var address = self.address
            AudioObjectRemovePropertyListener(AudioObjectID(kAudioObjectSystemObject), &address, listener, key)
            lock.withLock { handlers[id] = nil }
        }
    }
}
