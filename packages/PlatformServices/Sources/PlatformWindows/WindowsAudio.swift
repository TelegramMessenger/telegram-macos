import Dispatch
import Foundation
import PlatformServices
#if os(Windows)
import WinSDK
#endif

public protocol WindowsAudioOutputDevice: AnyObject {
    var bufferFrames: Int { get }
    func prepareToStart() -> Bool
    func write(_ bytes: [UInt8], count: Int) -> Bool
    func interrupt()
    func close()
}

public protocol WindowsAudioDefaultSource: AnyObject {
    func defaultOutputIdentifier() -> String?
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation?
}

public protocol WindowsAudioHost: AnyObject {
    func openOutput(_ format: PlatformPCMFormat) -> WindowsAudioOutputDevice?
    func monotonicTime() -> Double
    var defaultOutputSource: WindowsAudioDefaultSource? { get }
}

public final class WindowsAudio: PlatformAudio {
    private let host: WindowsAudioHost

    public init(host: WindowsAudioHost) {
        self.host = host
    }

    public convenience init() {
        #if os(Windows)
        self.init(host: SystemWindowsAudioHost())
        #else
        self.init(host: UnavailableWindowsAudioHost())
        #endif
    }

    public func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
        guard format.sampleRate > 0, (1 ... 2).contains(format.channels) else { return nil }
        guard let device = host.openOutput(format) else { return nil }
        return WindowsPCMOutput(format: format, speed: speed, gain: gain, source: source, device: device)
    }

    public func makeOutputClock() -> PlatformMediaClock {
        HeadlessMediaClock(now: host.monotonicTime)
    }

    public func makeHostClock() -> PlatformMediaClock {
        HeadlessMediaClock(now: host.monotonicTime)
    }

    public func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? {
        guard let source = host.defaultOutputSource else { return nil }
        let lock = NSLock()
        var currentID = source.defaultOutputIdentifier()
        var active = true
        let raw = source.observeChanges {
            let nextID = source.defaultOutputIdentifier()
            let shouldNotify: Bool = lock.withLock {
                guard active, nextID != currentID else { return false }
                currentID = nextID
                return true
            }
            if shouldNotify { changed() }
        }
        guard let raw else { return nil }
        return PlatformBlockObservation {
            lock.withLock { active = false }
            raw.cancel()
        }
    }
}

public final class WindowsPCMOutput: PlatformPCMOutput {
    private enum Phase {
        case stopped
        case running
        case closed
    }

    private let format: PlatformPCMFormat
    private let source: PlatformPCMSource
    private let device: WindowsAudioOutputDevice
    private let processor: WindowsPCMProcessor
    private let pumpQueue = DispatchQueue(label: "org.telegram.PlatformWindows.audio-output", qos: .userInteractive)
    private let condition = NSCondition()

    private var phase = Phase.stopped
    private var starting = false
    private var pumpActive = false
    private var pumpThread: Thread?
    private var deviceClosed = false
    private var currentSpeed: Double
    private var currentGain: Float

    init(format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource, device: WindowsAudioOutputDevice) {
        self.format = format
        self.source = source
        self.device = device
        processor = WindowsPCMProcessor(format: format)
        currentSpeed = WindowsPCMProcessor.sanitizeSpeed(speed)
        currentGain = WindowsPCMProcessor.sanitizeGain(gain)
    }

    deinit {
        close()
    }

    public var isRunning: Bool {
        condition.lock()
        defer { condition.unlock() }
        return phase == .running
    }

    public func start() -> Bool {
        condition.lock()
        while (starting || (pumpActive && phase != .running)) && pumpThread !== Thread.current {
            condition.wait()
        }
        guard phase != .closed else {
            condition.unlock()
            return false
        }
        if phase == .running {
            condition.unlock()
            return true
        }
        starting = true
        condition.unlock()

        let ready = device.prepareToStart()

        condition.lock()
        starting = false
        guard ready, phase != .closed else {
            condition.broadcast()
            condition.unlock()
            return false
        }
        phase = .running
        pumpActive = true
        condition.broadcast()
        condition.unlock()

        pumpQueue.async { [weak self] in
            self?.runPump()
        }
        return true
    }

    public func stop() {
        _ = pauseAndWait()
    }

    public func close() {
        condition.lock()
        let wasClosed = phase == .closed
        phase = .closed
        condition.unlock()

        if !wasClosed {
            device.interrupt()
        }

        waitForPumpExit()

        condition.lock()
        let shouldClose = !deviceClosed && pumpThread !== Thread.current
        if shouldClose {
            deviceClosed = true
        }
        condition.unlock()

        if shouldClose {
            device.close()
        }
    }

    public func setSpeed(_ speed: Double) {
        let sanitized = WindowsPCMProcessor.sanitizeSpeed(speed)
        condition.lock()
        currentSpeed = sanitized
        condition.unlock()
    }

    public func setVolume(_ gain: Float) {
        let sanitized = WindowsPCMProcessor.sanitizeGain(gain)
        condition.lock()
        currentGain = sanitized
        condition.unlock()
    }

    public func reset(_ reposition: () -> Void) {
        let wasRunning = pauseAndWait()
        processor.reset()
        reposition()
        if wasRunning {
            _ = start()
        }
    }

    private func pauseAndWait() -> Bool {
        condition.lock()
        let wasRunning = phase == .running
        if wasRunning {
            phase = .stopped
        }
        condition.unlock()

        if wasRunning {
            device.interrupt()
        }
        waitForPumpExit()
        return wasRunning
    }

    private func waitForPumpExit() {
        condition.lock()
        while (starting || pumpActive) && pumpThread !== Thread.current {
            condition.wait()
        }
        condition.unlock()
    }

    private func runPump() {
        condition.lock()
        pumpThread = Thread.current
        condition.unlock()

        defer {
            var closeAfterExit = false
            condition.lock()
            pumpThread = nil
            pumpActive = false
            if phase == .closed && !deviceClosed {
                deviceClosed = true
                closeAfterExit = true
            }
            condition.broadcast()
            condition.unlock()
            if closeAfterExit {
                device.close()
            }
        }

        let chunkFrames = max(1, device.bufferFrames)
        let chunkBytes = chunkFrames * format.bytesPerFrame
        var buffer = [UInt8](repeating: 0, count: chunkBytes)

        while true {
            condition.lock()
            let active = phase == .running
            let speed = currentSpeed
            let gain = currentGain
            condition.unlock()
            guard active else { break }

            processor.render(into: &buffer, count: chunkBytes, speed: speed, gain: gain, source: source)

            condition.lock()
            let stillRunning = phase == .running
            condition.unlock()
            guard stillRunning else { break }

            if !device.write(buffer, count: chunkBytes) {
                condition.lock()
                if phase == .running {
                    phase = .stopped
                }
                condition.unlock()
                break
            }
        }
    }
}

private final class UnavailableWindowsAudioHost: WindowsAudioHost {
    func openOutput(_ format: PlatformPCMFormat) -> WindowsAudioOutputDevice? { nil }
    func monotonicTime() -> Double { ProcessInfo.processInfo.systemUptime }
    var defaultOutputSource: WindowsAudioDefaultSource? { nil }
}

#if os(Windows)
private final class SystemWindowsAudioHost: WindowsAudioHost {
    private let frequency: Double
    private let defaultSource = SystemWindowsAudioDefaultSource()

    init() {
        var freq = LARGE_INTEGER()
        if QueryPerformanceFrequency(&freq), freq.QuadPart > 0 {
            frequency = Double(freq.QuadPart)
        } else {
            frequency = 0
        }
    }

    func openOutput(_ format: PlatformPCMFormat) -> WindowsAudioOutputDevice? {
        SystemWindowsWaveOutDevice(format: format)
    }

    func monotonicTime() -> Double {
        guard frequency > 0 else { return ProcessInfo.processInfo.systemUptime }
        var counter = LARGE_INTEGER()
        guard QueryPerformanceCounter(&counter) else { return ProcessInfo.processInfo.systemUptime }
        return Double(counter.QuadPart) / frequency
    }

    var defaultOutputSource: WindowsAudioDefaultSource? { defaultSource }
}

private final class SystemWindowsWaveOutDevice: WindowsAudioOutputDevice {
    private struct Slot {
        let header: UnsafeMutablePointer<WAVEHDR>
        let data: UnsafeMutablePointer<CChar>
    }

    private static let slotCount = 4

    let bufferFrames: Int
    private let bufferBytes: Int
    private let lock = NSLock()
    private var handle: HWAVEOUT?
    private var doneEvent: HANDLE?
    private var stopEvent: HANDLE?
    private var slots: [Slot] = []
    private var inFlight: [Bool]
    private var nextSlot = 0
    private var interrupted = false

    init?(format: PlatformPCMFormat) {
        let frames = max(256, format.sampleRate / 50)
        bufferFrames = frames
        bufferBytes = frames * format.bytesPerFrame
        inFlight = [Bool](repeating: false, count: Self.slotCount)

        guard let done = CreateEventW(nil, false, false, nil) else { return nil }
        guard let stop = CreateEventW(nil, true, false, nil) else {
            CloseHandle(done)
            return nil
        }
        doneEvent = done
        stopEvent = stop

        var waveFormat = WAVEFORMATEX(
            wFormatTag: WORD(WAVE_FORMAT_PCM),
            nChannels: WORD(format.channels),
            nSamplesPerSec: DWORD(format.sampleRate),
            nAvgBytesPerSec: DWORD(format.sampleRate * format.bytesPerFrame),
            nBlockAlign: WORD(format.bytesPerFrame),
            wBitsPerSample: 16,
            cbSize: 0
        )
        var opened: HWAVEOUT?
        let status = waveOutOpen(&opened, UInt32.max, &waveFormat, DWORD_PTR(UInt(bitPattern: done)), 0, DWORD(CALLBACK_EVENT))
        guard status == MMSYSERR_NOERROR, let opened else {
            CloseHandle(done)
            CloseHandle(stop)
            doneEvent = nil
            stopEvent = nil
            return nil
        }
        handle = opened
        ResetEvent(done)

        var created: [Slot] = []
        created.reserveCapacity(Self.slotCount)
        for _ in 0 ..< Self.slotCount {
            let header = UnsafeMutablePointer<WAVEHDR>.allocate(capacity: 1)
            header.initialize(to: WAVEHDR())
            let data = UnsafeMutablePointer<CChar>.allocate(capacity: bufferBytes)
            data.initialize(repeating: 0, count: bufferBytes)
            header.pointee.lpData = data
            header.pointee.dwBufferLength = DWORD(bufferBytes)
            if waveOutPrepareHeader(opened, header, UINT(MemoryLayout<WAVEHDR>.size)) != MMSYSERR_NOERROR {
                header.deallocate()
                data.deallocate()
                slots = created
                close()
                return nil
            }
            created.append(Slot(header: header, data: data))
        }
        slots = created
    }

    deinit {
        close()
    }

    func prepareToStart() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard handle != nil, let stopEvent, let doneEvent else { return false }
        interrupted = false
        ResetEvent(stopEvent)
        ResetEvent(doneEvent)
        for index in slots.indices {
            if inFlight[index], (slots[index].header.pointee.dwFlags & DWORD(WHDR_DONE)) != 0 {
                inFlight[index] = false
            }
        }
        return true
    }

    func write(_ bytes: [UInt8], count: Int) -> Bool {
        let events: (HANDLE, HANDLE)? = lock.withLock {
            guard !interrupted, handle != nil, let doneEvent, let stopEvent else { return nil }
            return (doneEvent, stopEvent)
        }
        guard let (doneEvent, stopEvent) = events else { return false }

        guard let slotIndex = waitForFreeSlot(doneEvent: doneEvent, stopEvent: stopEvent) else {
            return false
        }

        let slot = slots[slotIndex]
        let copyCount = min(count, bufferBytes)
        bytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress, copyCount > 0 {
                UnsafeMutableRawPointer(slot.data).copyMemory(from: base, byteCount: copyCount)
            }
        }
        if copyCount < bufferBytes {
            memset(slot.data.advanced(by: copyCount), 0, bufferBytes - copyCount)
        }
        slot.header.pointee.dwBufferLength = DWORD(copyCount)

        return lock.withLock {
            guard !interrupted, let handle else { return false }
            let status = waveOutWrite(handle, slot.header, UINT(MemoryLayout<WAVEHDR>.size))
            guard status == MMSYSERR_NOERROR else { return false }
            inFlight[slotIndex] = true
            nextSlot = (slotIndex + 1) % slots.count
            return true
        }
    }

    func interrupt() {
        lock.lock()
        interrupted = true
        if let stopEvent {
            SetEvent(stopEvent)
        }
        if let handle {
            _ = waveOutReset(handle)
        }
        lock.unlock()
    }

    func close() {
        let state: (HWAVEOUT?, HANDLE?, HANDLE?, [Slot]) = lock.withLock {
            let current = (handle, doneEvent, stopEvent, slots)
            interrupted = true
            handle = nil
            doneEvent = nil
            stopEvent = nil
            slots = []
            return current
        }
        if let stop = state.2 {
            SetEvent(stop)
        }
        if let handle = state.0 {
            _ = waveOutReset(handle)
            for slot in state.3 {
                var attempts = 0
                while (slot.header.pointee.dwFlags & DWORD(WHDR_INQUEUE)) != 0 && attempts < 20 {
                    if let done = state.1 {
                        _ = WaitForSingleObject(done, 10)
                    } else {
                        Thread.sleep(forTimeInterval: 0.01)
                    }
                    attempts += 1
                }
                _ = waveOutUnprepareHeader(handle, slot.header, UINT(MemoryLayout<WAVEHDR>.size))
                slot.header.deallocate()
                slot.data.deallocate()
            }
            _ = waveOutClose(handle)
        } else {
            for slot in state.3 {
                slot.header.deallocate()
                slot.data.deallocate()
            }
        }
        if let done = state.1 { CloseHandle(done) }
        if let stop = state.2 { CloseHandle(stop) }
    }

    private func waitForFreeSlot(doneEvent: HANDLE, stopEvent: HANDLE) -> Int? {
        var handles: [HANDLE?] = [stopEvent, doneEvent]
        while true {
            if WaitForSingleObject(stopEvent, 0) == WAIT_OBJECT_0 {
                return nil
            }
            for offset in 0 ..< slots.count {
                let index = (nextSlot + offset) % slots.count
                if !inFlight[index] {
                    return index
                }
                if (slots[index].header.pointee.dwFlags & DWORD(WHDR_DONE)) != 0 {
                    inFlight[index] = false
                    return index
                }
            }
            let waited = WaitForMultipleObjects(2, &handles, false, 500)
            if waited == WAIT_OBJECT_0 {
                return nil
            }
            if waited != WAIT_OBJECT_0 + 1 && waited != DWORD(WAIT_TIMEOUT) {
                return nil
            }
        }
    }
}

private final class SystemWindowsAudioDefaultSource: WindowsAudioDefaultSource {
    private static let renderRoot = #"SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render"#
    private static let drvQueryFunctionInstanceID: UINT = 0x0800 + 17
    private static let drvQueryFunctionInstanceIDSize: UINT = 0x0800 + 18

    func defaultOutputIdentifier() -> String? {
        guard waveOutGetNumDevs() > 0 else { return nil }
        if let endpointID = queryDeviceEndpointID() {
            return endpointID
        }
        var caps = WAVEOUTCAPSW()
        guard waveOutGetDevCapsW(0, &caps, UINT(MemoryLayout<WAVEOUTCAPSW>.size)) == MMSYSERR_NOERROR else { return nil }
        var units: [UInt16] = []
        for child in Mirror(reflecting: caps.szPname).children {
            guard let unit = child.value as? UInt16, unit != 0 else { break }
            units.append(unit)
        }
        return units.isEmpty ? nil : String(decoding: units, as: UTF16.self)
    }

    private final class RegistryWatchState {
        private let lock = NSLock()
        private var cancelled = false
        private var stopEvent: HANDLE?

        init(stopEvent: HANDLE) {
            self.stopEvent = stopEvent
        }

        var isCancelled: Bool {
            lock.withLock { cancelled }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            if let stopEvent {
                _ = SetEvent(stopEvent)
            }
            lock.unlock()
        }

        func finish() {
            lock.lock()
            let event = stopEvent
            stopEvent = nil
            lock.unlock()
            if let event {
                CloseHandle(event)
            }
        }
    }

    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation? {
        var key: HKEY?
        let widePath = Array(Self.renderRoot.utf16) + [0]
        let access = REGSAM(KEY_NOTIFY | KEY_WOW64_64KEY)
        guard RegOpenKeyExW(HKEY_LOCAL_MACHINE, widePath, 0, access, &key) == ERROR_SUCCESS, let key else { return nil }
        guard let changeEvent = CreateEventW(nil, false, false, nil) else {
            RegCloseKey(key)
            return nil
        }
        guard let stopEvent = CreateEventW(nil, true, false, nil) else {
            CloseHandle(changeEvent)
            RegCloseKey(key)
            return nil
        }

        let state = RegistryWatchState(stopEvent: stopEvent)
        let filter = DWORD(REG_NOTIFY_CHANGE_NAME | REG_NOTIFY_CHANGE_LAST_SET)

        DispatchQueue.global(qos: .utility).async {
            var handles: [HANDLE?] = [stopEvent, changeEvent]
            defer {
                state.finish()
                CloseHandle(changeEvent)
                RegCloseKey(key)
            }
            while !state.isCancelled {
                let status = RegNotifyChangeKeyValue(key, true, filter, changeEvent, true)
                guard status == ERROR_SUCCESS else { break }
                let waited = WaitForMultipleObjects(2, &handles, false, INFINITE)
                if waited == WAIT_OBJECT_0 || state.isCancelled {
                    break
                }
                if waited == WAIT_OBJECT_0 + 1 {
                    handler()
                } else {
                    break
                }
            }
        }

        return PlatformBlockObservation {
            state.cancel()
        }
    }

    private func queryDeviceEndpointID() -> String? {
        var sizeBytes: DWORD = 0
        let device0 = HWAVEOUT(bitPattern: 0)
        let sizeStatus = withUnsafeMutablePointer(to: &sizeBytes) { ptr in
            waveOutMessage(device0, Self.drvQueryFunctionInstanceIDSize, DWORD_PTR(UInt(bitPattern: ptr)), 0)
        }
        guard sizeStatus == MMSYSERR_NOERROR, sizeBytes >= 2, sizeBytes <= 4096 else { return nil }
        var buffer = [WCHAR](repeating: 0, count: Int(sizeBytes / 2) + 1)
        let readStatus = buffer.withUnsafeMutableBytes { raw in
            waveOutMessage(device0, Self.drvQueryFunctionInstanceID, DWORD_PTR(UInt(bitPattern: raw.baseAddress)), DWORD_PTR(sizeBytes))
        }
        guard readStatus == MMSYSERR_NOERROR else { return nil }
        let decoded = String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
        return decoded.isEmpty ? nil : decoded
    }
}
#endif
