final class DecodedFrameBuffer<Frame> {
    enum Status: Equatable {
        case buffering(progress: Double)
        case full(until: Double)
        case finished(at: Double)
    }

    private let video: Bool
    private let lowWaterFrameCount: Double
    private var frames: [Frame?]
    private var head = 0
    private var bufferedUntil: Double?
    private var waiting = false
    private(set) var count = 0
    private(set) var ended = false
    private(set) var hasFailed = false

    init(video: Bool, capacity: Int) {
        let limit = max(1, min(256, capacity))
        self.video = video
        lowWaterFrameCount = Double(max(1, limit / 2))
        frames = Array(repeating: nil, count: limit)
    }

    func append(_ frame: Frame, endTime: @autoclosure () -> Double) -> Bool {
        guard !hasFailed, count < frames.count else { return false }
        frames[(head + count) % frames.count] = frame
        count += 1
        bufferedUntil = max(bufferedUntil ?? 0, endTime())
        return true
    }

    func take() -> Frame? {
        guard count > 0 else { return nil }
        let frame = frames[head]
        frames[head] = nil
        head = (head + 1) % frames.count
        count -= 1
        return frame
    }

    func finish() {
        ended = true
        waiting = false
    }

    func fail() {
        hasFailed = true
        frames.removeAll()
        count = 0
        bufferedUntil = nil
        ended = false
        waiting = false
    }

    func status(at timestamp: Double, duration: @autoclosure () -> Double, frameDuration: (Frame) -> Double, request: (Double) -> Void) -> Status {
        let target = timestamp + (video ? 0.15 : 3.0)
        let needsPriming = bufferedUntil == nil && !ended && !hasFailed
        if needsPriming { request(target) }
        guard !hasFailed else { return .buffering(progress: 0) }
        if ended { return .finished(at: bufferedUntil ?? duration()) }
        let decodedEnd = bufferedUntil ?? timestamp
        var lowWater = video ? 0.03 : 2.0
        if let duration = frames[head].map(frameDuration), duration.isFinite, duration > 0 {
            lowWater = min(lowWater, duration * lowWaterFrameCount)
        }
        let buffered = decodedEnd - timestamp
        let refillAt = timestamp + max(0, buffered - lowWater)
        if refillAt <= timestamp && !needsPriming { request(target) }
        if buffered < lowWater {
            let stall = min(video ? 0.01 : 1.0, lowWater / 2)
            if buffered > stall && !waiting { return .full(until: decodedEnd) }
            waiting = true
            return .buffering(progress: max(0, buffered / lowWater))
        }
        waiting = false
        return .full(until: refillAt > timestamp ? refillAt : decodedEnd)
    }
}
