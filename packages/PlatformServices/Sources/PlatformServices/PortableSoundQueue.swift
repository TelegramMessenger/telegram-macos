import Foundation

public final class PortableSoundQueue: PlatformPCMSource {
    private struct Chunk {
        var start: Int64
        var data: Data
        let size: Int
        var frames: Int64 { Int64(data.count / size) }
    }

    private static let longestDeviceBuffer = 0.5
    private static let patience = 0.3
    private static let longestPause = 0.25
    private static let farApart = 0.1
    private static let settling = 0.2

    public let format: PlatformPCMFormat
    private let onRoom: ((PortableSoundQueue) -> Void)?
    var onGain: (() -> Void)?
    var onFlush: (() -> Void)?
    var onClock: (() -> Void)?

    private let clock: PortableMediaClock
    private let now: () -> Double
    private let lock = NSLock()
    private var chunks: [Chunk] = []
    private var queued: Int64 = 0
    private var position: Int64 = 0
    private var handed: Int64?
    private var isDriving = false
    private var isMeasuring = false
    private var waitingSince: Double?
    private var deviceLead = 0.0
    private var settlesUntil = 0.0
    private var lastRender = 0.0
    private var lastLength = 0.0
    private var isClosed = false
    private var muted: Bool
    private var level: Float

    init(_ format: PlatformPCMFormat, clock: PortableMediaClock, muted: Bool, volume: Float, now: @escaping () -> Double,
         onRoom: ((PortableSoundQueue) -> Void)?) {
        (self.format, self.clock, self.muted, level, self.now, self.onRoom) = (format, clock, muted, volume, now, onRoom)
    }

    public var hasRoom: Bool { lock.withLock { !isClosed && queued < Int64(format.sampleRate) } }
    var gain: Float { lock.withLock { muted ? 0 : level } }

    public var isMuted: Bool {
        get { lock.withLock { muted } }
        set {
            lock.withLock { muted = newValue }
            onGain?()
        }
    }

    public var volume: Float {
        get { lock.withLock { level } }
        set {
            lock.withLock { level = newValue }
            onGain?()
        }
    }

    public func append(_ data: Data, at seconds: Double) {
        guard let start = frame(seconds), data.count >= format.bytesPerFrame else { return }
        lock.withLock {
            guard !isClosed else { return }
            let chunk = Chunk(start: start, data: data.prefix(data.count / format.bytesPerFrame * format.bytesPerFrame), size: format.bytesPerFrame)
            chunks.append(chunk)
            queued += chunk.frames
        }
    }

    public func flush() {
        lock.withLock {
            (chunks, queued, handed) = ([], 0, nil)
            if isDriving, clock.requestedRate > 0 { wait() }
            isDriving = false
        }
        onFlush?()
        onRoom?(self)
    }

    public func render(into bytes: inout [UInt8], count: Int) -> Int {
        let space = max(0, min(count, bytes.count))
        bytes.replaceSubrange(0 ..< space, with: repeatElement(0, count: space))
        var clockMoved = false
        let filled: Int = lock.withLock {
            let rate = clock.requestedRate
            guard !isClosed, rate > 0 else { return 0 }
            let time = now(), wanted = Int64(space / format.bytesPerFrame)
            (lastRender, lastLength) = (time, seconds(wanted) / rate)
            if waitingSince != nil { isDriving = false }
            if !isDriving { align() }
            drop(before: position)
            guard !chunks.isEmpty, wanted > 0 else {
                clockMoved = starve(at: time)
                return 0
            }
            let from = position
            let written = copy(into: &bytes, frames: wanted)
            guard written > 0 else { return 0 }
            clockMoved = !isDriving
            drive(from: from, at: time, rate: rate)
            waitingSince = written < wanted ? time : nil
            return Int(written) * format.bytesPerFrame
        }
        if clockMoved { onClock?() }
        onRoom?(self)
        return filled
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

    func measureAgain() {
        lock.withLock { isMeasuring = true }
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
            if !isDriving, waitingSince == nil, let played = frame(clock.seconds) { drop(before: played) }
            return released
        }
        if released { onClock?() }
        onRoom?(self)
    }

    private func align() {
        guard let played = frame(clock.seconds) else { return }
        if let handed, let head = chunks.first, abs(head.start - handed) <= contiguous, handed >= played,
           seconds(handed - played) <= Self.longestDeviceBuffer {
            (position, deviceLead) = (handed, seconds(handed - played))
        } else {
            (position, deviceLead) = (played, 0)
        }
    }

    private func copy(into bytes: inout [UInt8], frames wanted: Int64) -> Int64 {
        let size = format.bytesPerFrame
        var written: Int64 = 0
        while written < wanted, let head = chunks.first {
            var gap = head.start - position
            if abs(gap) <= contiguous { gap = 0 }
            if gap > 0 {
                let quiet = min(gap, wanted - written)
                written += quiet
                position += quiet
                continue
            }
            let late = -gap
            let take = max(0, min(head.frames - late, wanted - written))
            let used = min(head.frames, late + take)
            if take > 0 {
                let source = head.data.dropFirst(Int(late) * size).prefix(Int(take) * size)
                bytes.replaceSubrange(Int(written) * size ..< Int(written + take) * size, with: source)
                written += take
                position += take
            }
            queued -= used
            if used == head.frames {
                chunks.removeFirst()
            } else {
                chunks[0] = Chunk(start: position, data: head.data.dropFirst(Int(used) * size), size: size)
            }
        }
        handed = position
        return written
    }

    private func drive(from: Int64, at time: Double, rate: Double) {
        let start = seconds(from), end = seconds(position)
        guard isDriving else {
            (isDriving, isMeasuring, settlesUntil) = (true, false, time + Self.longestDeviceBuffer)
            clock.follow(start - deviceLead, until: end)
            return
        }
        let lead = start - clock.estimate
        if isMeasuring {
            (isMeasuring, deviceLead, settlesUntil) = (false, min(max(lead, 0), Self.longestDeviceBuffer), time + Self.longestDeviceBuffer)
        } else if time < settlesUntil, lead > deviceLead {
            deviceLead = min(lead, Self.longestDeviceBuffer)
        }
        let error = lead - deviceLead
        if abs(error) > Self.farApart * max(1, rate) {
            clock.follow(start - deviceLead, until: end)
        } else {
            clock.correct(by: error * min(1, lastLength / Self.settling), until: end)
        }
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

    private var contiguous: Int64 { Int64(format.sampleRate / 500) }

    private func seconds(_ frames: Int64) -> Double {
        Double(frames) / Double(format.sampleRate)
    }

    private func frame(_ seconds: Double) -> Int64? {
        let value = (seconds * Double(format.sampleRate)).rounded()
        return abs(value) < 1e15 ? Int64(value) : nil
    }
}
