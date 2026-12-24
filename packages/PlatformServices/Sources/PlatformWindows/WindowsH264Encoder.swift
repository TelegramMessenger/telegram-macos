import Foundation
import PlatformServices

public final class WindowsVideoSample {
    public let frame: PlatformVideoFrame
    public let time: PlatformVideoTime

    public init(frame: PlatformVideoFrame, time: PlatformVideoTime) {
        self.frame = frame
        self.time = time
    }
}

public struct WindowsH264Format: Equatable {
    public let width: UInt32
    public let height: UInt32
    public let frameRate: UInt32
    public let frameRateBase: UInt32
    public let keyFrameInterval: UInt32
    public let bitRate: UInt32

    public init?(_ configuration: PlatformH264EncoderConfiguration) {
        let edges = 48 ... PlatformVideoFrame.maximumEdge
        guard edges.contains(configuration.width), edges.contains(configuration.height),
              configuration.width.isMultiple(of: 2), configuration.height.isMultiple(of: 2),
              configuration.keyFrameInterval > 0, let keyFrameInterval = UInt32(exactly: configuration.keyFrameInterval),
              configuration.bitRate > 0, let bitRate = UInt32(exactly: configuration.bitRate) else { return nil }
        let rate = configuration.frameRate.isFinite && configuration.frameRate > 0 ? min(max(configuration.frameRate, 1), 240) : 30
        width = UInt32(configuration.width)
        height = UInt32(configuration.height)
        frameRate = UInt32((rate * 1000).rounded())
        frameRateBase = 1000
        self.keyFrameInterval = keyFrameInterval
        self.bitRate = bitRate
    }
}

public struct WindowsH264Packet: Equatable {
    public let bytes: [UInt8]
    public let time: Int64
    public let isKeyFrame: Bool

    public init(bytes: [UInt8], time: Int64, isKeyFrame: Bool) {
        self.bytes = bytes
        self.time = time
        self.isKeyFrame = isKeyFrame
    }
}

public protocol WindowsH264Session: AnyObject {
    var header: [UInt8] { get }
    func write(_ planes: [UInt8], time: Int64) -> [WindowsH264Packet]?
    func finish() -> [WindowsH264Packet]?
}

private final class WindowsVideoBuffer: PlatformVideoBuffer {
    let sample: WindowsVideoSample
    let time: Int64
    let ticks: Int64
    var presentationTime: Double { sample.time.seconds }

    init(sample: WindowsVideoSample, time: Int64, ticks: Int64) {
        self.sample = sample
        self.time = time
        self.ticks = ticks
    }
}

public final class WindowsH264Encoder: PlatformH264Encoder {
    private enum State { case open, finished, failed, invalidated }
    private typealias Waiting = (ticks: Int64, completion: (PlatformH264Output) -> Void)

    private static let clock: Int32 = 10_000_000

    private let format: WindowsH264Format
    private let timescale: Int32
    private let session: WindowsH264Session
    private let stream: WindowsH264Stream
    private let queue = DispatchQueue(label: "PlatformWindows.h264")
    private let lock = NSLock()
    private var state = State.open
    private var lastTime: Int64?
    private var look: PlatformVideoFrame.Look?
    private var decoderConfiguration: Data?
    private var waiting: [Int64: Waiting] = [:]

    public init?(configuration: PlatformH264EncoderConfiguration, open: (WindowsH264Format) -> WindowsH264Session?) {
        guard configuration.timescale > 0, let format = WindowsH264Format(configuration), let session = open(format),
              let stream = WindowsH264Stream(header: session.header) else { return nil }
        self.format = format
        self.session = session
        self.stream = stream
        timescale = configuration.timescale
    }

    public func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer? {
        guard let sample = sampleBuffer as? WindowsVideoSample, sample.frame.look.turn == .none,
              sample.frame.width == Int(format.width), sample.frame.height == Int(format.height),
              let time = Self.ticks(sample.time, in: Self.clock), let ticks = Self.ticks(sample.time, in: timescale) else { return nil }
        return WindowsVideoBuffer(sample: sample, time: time, ticks: ticks)
    }

    public func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool {
        guard let buffer = buffer as? WindowsVideoBuffer else { return false }
        let frame = buffer.sample.frame
        return lock.withLock {
            guard state == .open, frame.width == Int(format.width), frame.height == Int(format.height),
                  look == nil || look == frame.look, lastTime.map({ buffer.time > $0 }) ?? true else { return false }
            look = frame.look
            lastTime = buffer.time
            queue.async { self.write(buffer, completion: completion) }
            return true
        }
    }

    public func finish() {
        let isFirst: Bool = lock.withLock {
            guard state == .open else { return false }
            state = .finished
            return true
        }
        queue.sync {
            guard isFirst, current == .finished else { return }
            deliver(session.finish())
            answerAll(.dropped)
        }
    }

    public func invalidate() {
        lock.withLock { state = .invalidated }
        queue.async { self.answerAll(.dropped) }
    }

    private var current: State { lock.withLock { state } }

    private func write(_ buffer: WindowsVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) {
        switch current {
        case .open, .finished: break
        case .failed: return completion(.failed)
        case .invalidated: return completion(.dropped)
        }
        if decoderConfiguration == nil { decoderConfiguration = stream.decoderConfiguration(look: buffer.sample.frame.look) }
        waiting[buffer.time] = (buffer.ticks, completion)
        deliver(session.write(buffer.sample.frame.planes, time: buffer.time))
    }

    private func deliver(_ packets: [WindowsH264Packet]?) {
        guard let packets else {
            lock.withLock { if state != .invalidated { state = .failed } }
            return answerAll(.failed)
        }
        for packet in packets {
            guard let frame = waiting.removeValue(forKey: packet.time) else { continue }
            let data = WindowsH264Stream.lengthPrefixed(packet.bytes)
            frame.completion(data.isEmpty ? .dropped : .frame(PlatformH264Frame(
                data: data, decoderConfiguration: decoderConfiguration, presentationTime: frame.ticks, duration: nil, isKeyFrame: packet.isKeyFrame
            )))
        }
    }

    private func answerAll(_ output: PlatformH264Output) {
        let frames = waiting.sorted { $0.key < $1.key }
        waiting = [:]
        for (_, frame) in frames { frame.completion(output) }
    }

    private static func ticks(_ time: PlatformVideoTime, in timescale: Int32) -> Int64? {
        let from = Int64(time.timescale), to = Int64(timescale)
        let whole = (time.ticks / from).multipliedReportingOverflow(by: to)
        let sum = whole.partialValue.addingReportingOverflow((time.ticks % from * to + from / 2) / from)
        return whole.overflow || sum.overflow ? nil : sum.partialValue
    }
}
