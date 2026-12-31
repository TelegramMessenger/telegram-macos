import Foundation
import PlatformServices

public final class MediaEncodePictures: PlatformH264Encoder {
    private enum State { case open, finished, failed, invalidated }

    private static let frameRates = 1.0 ... 240.0
    private static let usualFrameRate = 30.0
    private static let maximumPending = 4

    private let configuration: PlatformH264EncoderConfiguration
    private let service: IsolatedService
    private let isCancelled: (() -> Bool)?
    private let queue = DispatchQueue(label: "MediaDecode.h264-encoder", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let lock = NSCondition()
    private var state = State.open
    private var pending = 0
    private var lastTime: Int64?
    private var look = PlatformVideoFrame.Look()
    private var session: MediaEncodeSession?

    public init?(_ configuration: PlatformH264EncoderConfiguration, service: IsolatedService = Platform.current.isolatedService(.mediaDecode), isCancelled: (() -> Bool)? = nil) {
        (self.configuration, self.service, self.isCancelled) = (configuration, service, isCancelled)
        queue.setSpecific(key: queueKey, value: true)
        guard open(look) else { return nil }
    }

    public func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer? {
        guard let sample = sampleBuffer as? MediaEncodeSample, sample.frame.look.turn == .none, sample.time.ticks(in: configuration.timescale) != nil,
              sample.frame.width == configuration.width, sample.frame.height == configuration.height else { return nil }
        return sample
    }

    public func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool {
        guard let sample = prepareBuffer(from: buffer) as? MediaEncodeSample, let time = sample.time.ticks(in: configuration.timescale) else { return false }
        let deadline = MediaDecodeWait.deadline(unless: isCancelled)
        while DispatchTime.now() < deadline, isCancelled?() != true {
            lock.lock()
            defer { lock.unlock() }
            if pending >= Self.maximumPending, state == .open {
                guard DispatchQueue.getSpecific(key: queueKey) == nil else { return false }
                _ = lock.wait(until: Date(timeIntervalSinceNow: 0.01))
                continue
            }
            guard state == .open, lastTime.map({ time > $0 && look == sample.frame.look }) ?? true else { return false }
            if lastTime == nil, look != sample.frame.look {
                look = sample.frame.look
                queue.async { [look] in if !self.open(look) { self.fail() } }
            }
            lastTime = time
            pending += 1
            queue.async {
                let output = self.write(sample.frame, at: time)
                self.lock.withLock {
                    self.pending -= 1
                    self.lock.broadcast()
                }
                completion(output)
            }
            return true
        }
        return false
    }

    public func finish() { end(.finished, waits: true) }

    public func invalidate() { end(.invalidated, waits: false) }

    private func end(_ last: State, waits: Bool) {
        lock.withLock {
            if state == .open || last == .invalidated { state = last }
            lock.broadcast()
        }
        queue.async { self.session = nil }
        if waits, DispatchQueue.getSpecific(key: queueKey) == nil {
            _ = MediaDecodeWait.wait(until: MediaDecodeWait.deadline(unless: isCancelled), unless: isCancelled) { done in
                self.queue.async { done(()) }
            }
        }
    }

    private func fail() {
        lock.withLock {
            if state != .invalidated { state = .failed }
            lock.broadcast()
        }
    }

    private func open(_ look: PlatformVideoFrame.Look) -> Bool {
        let rate = configuration.frameRate.isFinite && configuration.frameRate > 0 ? configuration.frameRate : Self.usualFrameRate
        guard let width = Int32(exactly: configuration.width), let height = Int32(exactly: configuration.height), MediaEncodeFormat.fits(width, height), configuration.timescale > 0,
              let interval = Int32(exactly: configuration.keyFrameInterval), let bitRate = Int32(exactly: configuration.bitRate), interval > 0, bitRate > 0 else { return false }
        session = nil
        session = MediaEncodeSession(.pictures(.init(
            width: width, height: height, thousandthsOfFrameRate: Int32((min(max(rate, Self.frameRates.lowerBound), Self.frameRates.upperBound) * 1000).rounded()),
            keyFrameInterval: interval, timescale: configuration.timescale, bitRate: bitRate, isBT601: look.matrix == .bt601, isFullRange: look.isFullRange
        )), service: service, isCancelled: isCancelled)
        return session?.header != nil
    }

    private func write(_ frame: PlatformVideoFrame, at time: Int64) -> PlatformH264Output {
        switch lock.withLock({ state }) {
        case .open, .finished: break
        case .failed: return .failed
        case .invalidated: return .dropped
        }
        guard let session, let packets = session.write(Data(frame.planes), time: time), packets.count <= 1, packets.allSatisfy({ $0.time == time }) else {
            fail()
            return .failed
        }
        guard let packet = packets.first, lock.withLock({ state }) != .invalidated else { return .dropped }
        return .frame(PlatformH264Frame(data: packet.data, decoderConfiguration: session.header, presentationTime: time, duration: nil, isKeyFrame: packet.isKeyFrame))
    }
}
