import Foundation
import PlatformServices

public final class LinuxVideoSample: PlatformVideoBuffer {
    public let frame: PlatformVideoFrame
    public let time: PlatformVideoTime
    public var presentationTime: Double { time.seconds }

    public init(frame: PlatformVideoFrame, time: PlatformVideoTime) {
        self.frame = frame
        self.time = time
    }
}

public struct LinuxH264Format: Equatable {
    public let width, height: Int
    public let frameRate: Float
    public let keyFrameInterval, bitRate: UInt32

    public init?(_ configuration: PlatformH264EncoderConfiguration) {
        let w = configuration.width, h = configuration.height
        guard (16 ... 2160).contains(min(w, h)), max(w, h) <= 3840, w.isMultiple(of: 2), h.isMultiple(of: 2),
              (1 ... 60).contains(configuration.frameRate),
              (1 ... Int(Int32.max)).contains(configuration.keyFrameInterval),
              (1 ... Int(Int32.max)).contains(configuration.bitRate) else { return nil }
        width = w
        height = h
        frameRate = Float(configuration.frameRate)
        keyFrameInterval = UInt32(configuration.keyFrameInterval)
        bitRate = UInt32(configuration.bitRate)
    }
}

public enum LinuxH264Packet {
    case nalUnits([Data])
    case dropped
}

public protocol LinuxH264Session: AnyObject {
    func write(_ planes: [UInt8], milliseconds: Int64) -> LinuxH264Packet?
}

public final class LinuxH264Encoder: PlatformH264Encoder {
    private enum State { case open, finishing, cancelled, failed }

    private let format: LinuxH264Format
    private let timescale: Int32
    private let open: (LinuxH264Format, PlatformVideoFrame.Look) -> LinuxH264Session?
    private let queue = DispatchQueue(label: "PlatformLinux.h264", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let lock = NSCondition()
    private let maximumPending = 4
    private var pending = 0
    private var state = State.open
    private var look: PlatformVideoFrame.Look?
    private var lastTime: Int64?
    private var origin: Int64?
    private var session: LinuxH264Session?
    private var stream = LinuxH264Stream()

    public init?(configuration: PlatformH264EncoderConfiguration, open: @escaping (LinuxH264Format, PlatformVideoFrame.Look) -> LinuxH264Session?) {
        guard configuration.timescale > 0, let format = LinuxH264Format(configuration) else { return nil }
        self.format = format
        timescale = configuration.timescale
        self.open = open
        queue.setSpecific(key: queueKey, value: true)
    }

    public func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer? {
        prepared(sampleBuffer)?.sample
    }

    private func prepared(_ input: AnyObject) -> (sample: LinuxVideoSample, ticks: Int64, milliseconds: Int64)? {
        guard let sample = input as? LinuxVideoSample, sample.frame.look.turn == .none,
              sample.frame.width == format.width, sample.frame.height == format.height,
              let time = sample.time.ticks(in: timescale), let ms = sample.time.ticks(in: 1000) else { return nil }
        return (sample, time, ms)
    }

    public func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool {
        guard let (sample, time, ms) = prepared(buffer) else { return false }
        return lock.withLock {
            while pending >= maximumPending && state == .open {
                guard DispatchQueue.getSpecific(key: queueKey) == nil else { return false }
                lock.wait()
            }
            guard state == .open, look == nil || look == sample.frame.look, lastTime.map({ time > $0 }) ?? true else { return false }
            pending += 1
            let first = origin ?? ms
            origin = first
            look = sample.frame.look
            lastTime = time
            queue.async {
                let output = self.write(sample.frame, at: time, milliseconds: ms - first)
                self.lock.withLock {
                    self.pending -= 1
                    self.lock.signal()
                }
                completion(output)
            }
            return true
        }
    }

    public func finish() {
        lock.withLock {
            if state == .open { state = .finishing }
            lock.broadcast()
        }
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            queue.async { self.session = nil }
        } else {
            queue.sync { self.session = nil }
        }
    }

    public func invalidate() {
        lock.withLock {
            state = .cancelled
            lock.broadcast()
        }
        queue.async { self.session = nil }
    }

    private func write(_ frame: PlatformVideoFrame, at time: Int64, milliseconds: Int64) -> PlatformH264Output {
        switch lock.withLock({ state }) {
        case .failed: return .failed
        case .cancelled: return .dropped
        case .open, .finishing: break
        }
        if session == nil { session = open(format, frame.look) }
        let packet = session?.write(frame.planes, milliseconds: milliseconds)
        let output = packet.flatMap { stream.output($0, at: time) }
        return lock.withLock {
            if state == .cancelled { return .dropped }
            if let output { return output }
            state = .failed
            lock.broadcast()
            return .failed
        }
    }
}
