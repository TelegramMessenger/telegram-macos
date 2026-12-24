#if !canImport(AppKit)
import Foundation
import MediaDecodeXPC
import PlatformServices

final class PortableSampleAudio: PlatformAudioSampleQueue, PlatformPCMSource {
    private struct Chunk {
        var start: Int64
        var data: Data
        var frames: Int64 { Int64(data.count / PortableSample.bytesPerFrame) }
    }

    static let capacity = Int64(PortableSample.sampleRate)
    private static let contiguous = Int64(PortableSample.sampleRate) / 500
    private static let longestDeviceBuffer = 0.5
    private static let patience = 0.3
    private static let longestPause = 0.25

    var onGain: (() -> Void)?
    var onFlush: (() -> Void)?
    var onClock: (() -> Void)?

    private let clock: PortableSampleClock
    private let now: () -> Double
    private let requests = PortableSampleRequests()
    private let lock = NSLock()
    private var chunks: [Chunk] = []
    private var queued: Int64 = 0
    private var position: Int64 = 0
    private var handed: Int64?
    private var isDriving = false
    private var waitingSince: Double?
    private var deviceLead = 0.0
    private var settlesUntil = 0.0
    private var lastRender = 0.0
    private var lastLength = 0.0
    private var isClosed = false
    private var muted: Bool
    private var level: Float

    init(clock: PortableSampleClock, muted: Bool, volume: Float, now: @escaping () -> Double) {
        (self.clock, self.muted, level, self.now) = (clock, muted, volume, now)
    }

    var isReadyForMoreMediaData: Bool { lock.withLock { !isClosed && queued < Self.capacity } }
    var queuedFrames: Int64 { lock.withLock { queued } }
    var gain: Float { lock.withLock { muted ? 0 : level } }

    var isMuted: Bool {
        get { lock.withLock { muted } }
        set {
            lock.withLock { muted = newValue }
            onGain?()
        }
    }

    var volume: Float {
        get { lock.withLock { level } }
        set {
            lock.withLock { level = newValue }
            onGain?()
        }
    }

    func enqueue(_ sample: AnyObject) {
        guard let (buffer, display) = PortableSample.read(sample), display != .hidden, let audio = PortableSample.audio(buffer),
              let start = Self.frame(buffer.position.seconds) else { return }
        lock.withLock {
            guard !isClosed else { return }
            let data = audio.data.prefix(audio.frames * PortableSample.bytesPerFrame)
            chunks.append(Chunk(start: start, data: data))
            queued += Int64(audio.frames)
        }
    }

    func flush() {
        lock.withLock {
            (chunks, queued, handed) = ([], 0, nil)
            if isDriving, clock.requestedRate > 0 { wait() }
            isDriving = false
        }
        onFlush?()
        ask()
    }

    func flushAndRemoveImage() {
        flush()
    }

    func stopRequestingMediaData() {
        requests.stop()
    }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        guard !lock.withLock({ isClosed }) else { return }
        requests.request(on: queue, using: block)
        ask()
    }

    func hold() {
        lock.withLock {
            isDriving = false
            wait()
        }
    }

    func pause() {
        lock.withLock { (isDriving, waitingSince) = (false, nil) }
    }

    func forget() {
        lock.withLock { handed = nil }
    }

    func rescale(by factor: Double) {
        lock.withLock {
            deviceLead = min(deviceLead * factor, Self.longestDeviceBuffer)
            settlesUntil = now() + Self.longestDeviceBuffer
        }
    }

    func playSilently() {
        let released = lock.withLock {
            guard isDriving || waitingSince != nil else { return false }
            release()
            return true
        }
        if released { onClock?() }
    }

    func close() {
        lock.withLock { (isClosed, isDriving, waitingSince, chunks, queued) = (true, false, nil, [], 0) }
        requests.stop()
    }

    func tick() {
        let released: Bool = lock.withLock {
            guard !isClosed, clock.requestedRate > 0 else { return false }
            let time = now()
            var released = false
            if let waitingSince, time - waitingSince >= Self.patience {
                release()
                released = true
            } else if isDriving, time - lastRender >= max(Self.longestPause, 3 * lastLength) {
                release()
                released = true
            }
            if !isDriving, waitingSince == nil, let played = Self.frame(clock.seconds) { drop(before: played) }
            return released
        }
        if released { onClock?() }
        ask()
    }

    func render(into bytes: inout [UInt8], count: Int) -> Int {
        let space = max(0, min(count, bytes.count))
        bytes.replaceSubrange(0 ..< space, with: repeatElement(0, count: space))
        var clockMoved = false
        let filled: Int = lock.withLock {
            let rate = clock.requestedRate
            guard !isClosed, rate > 0 else { return 0 }
            let time = now(), wanted = Int64(space / PortableSample.bytesPerFrame)
            (lastRender, lastLength) = (time, Double(wanted) / Double(PortableSample.sampleRate) / rate)
            if !isDriving { align() }
            drop(before: position)
            guard !chunks.isEmpty, wanted > 0 else {
                clockMoved = starve(at: time)
                return 0
            }
            let from = position
            let written = copy(into: &bytes, frames: wanted)
            guard written > 0 else { return 0 }
            clockMoved = !isDriving || waitingSince != nil
            drive(from: from, at: time, rate: rate)
            waitingSince = written < wanted ? time : nil
            return Int(written) * PortableSample.bytesPerFrame
        }
        if clockMoved { onClock?() }
        ask()
        return filled
    }

    private func align() {
        guard let played = Self.frame(clock.seconds) else { return }
        if let handed, let head = chunks.first, abs(head.start - handed) <= Self.contiguous, handed >= played,
           seconds(handed - played) <= Self.longestDeviceBuffer {
            (position, deviceLead) = (handed, seconds(handed - played))
        } else {
            (position, deviceLead) = (played, 0)
        }
    }

    private func copy(into bytes: inout [UInt8], frames wanted: Int64) -> Int64 {
        let size = PortableSample.bytesPerFrame
        var written: Int64 = 0
        while written < wanted, let head = chunks.first {
            var gap = head.start - position
            if abs(gap) <= Self.contiguous { gap = 0 }
            if gap > 0 {
                let quiet = min(gap, wanted - written)
                written += quiet
                position += quiet
                continue
            }
            let late = -gap
            let take = max(0, min(head.frames - late, wanted - written))
            let used = min(head.frames, late + take)
            let source = head.data.dropFirst(Int(late) * size).prefix(Int(take) * size)
            bytes.replaceSubrange(Int(written) * size ..< Int(written + take) * size, with: source)
            written += take
            position += take
            queued -= used
            if used == head.frames {
                chunks.removeFirst()
            } else {
                chunks[0] = Chunk(start: position, data: head.data.dropFirst(Int(used) * size))
            }
        }
        handed = position
        return written
    }

    private func drive(from: Int64, at time: Double, rate: Double) {
        let start = seconds(from), end = seconds(position)
        guard isDriving else {
            (isDriving, settlesUntil) = (true, time + Self.longestDeviceBuffer)
            clock.follow(start - deviceLead, until: end)
            return
        }
        let lead = start - clock.estimate
        if time < settlesUntil, lead > deviceLead { deviceLead = min(lead, Self.longestDeviceBuffer) }
        let tolerance = 0.03 * max(1, rate)
        clock.follow(abs(lead - deviceLead) > tolerance ? start - deviceLead : nil, until: end)
    }

    private func starve(at time: Double) -> Bool {
        guard isDriving || waitingSince != nil else { return false }
        let since = waitingSince ?? time
        waitingSince = since
        if time - since >= Self.patience {
            release()
            return true
        }
        if isDriving, clock.estimate >= seconds(position) { clock.stall() }
        return false
    }

    private func wait() {
        waitingSince = now()
        clock.hold()
    }

    private func release() {
        (isDriving, waitingSince) = (false, nil)
        clock.release()
    }

    private func drop(before played: Int64) {
        while let head = chunks.first, head.start + head.frames <= played {
            queued -= head.frames
            chunks.removeFirst()
        }
    }

    private func ask() {
        requests.ask(while: { isReadyForMoreMediaData })
    }

    private func seconds(_ frames: Int64) -> Double {
        Double(frames) / Double(PortableSample.sampleRate)
    }

    private static func frame(_ seconds: Double) -> Int64? {
        let value = (seconds * Double(PortableSample.sampleRate)).rounded()
        return abs(value) < 1e15 ? Int64(value) : nil
    }
}
#endif
