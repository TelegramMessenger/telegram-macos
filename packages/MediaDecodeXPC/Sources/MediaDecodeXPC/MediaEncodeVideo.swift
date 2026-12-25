import Foundation
import PlatformServices

public final class MediaEncodeVideo: PlatformVideoEncoder {
    private final class Job {
        private enum State { case ready, running, over }

        let configuration: PlatformVideoEncoderConfiguration
        let writer: PlatformMovieWriter
        private let lock = NSLock()
        private var state = State.ready

        init(_ configuration: PlatformVideoEncoderConfiguration, _ writer: PlatformMovieWriter) { (self.configuration, self.writer) = (configuration, writer) }

        var isRunning: Bool { lock.withLock { state == .running } }

        func start() -> Bool {
            lock.withLock {
                guard state == .ready else { return false }
                state = .running
                return true
            }
        }

        func end() -> Bool {
            lock.withLock {
                defer { state = .over }
                return state == .running
            }
        }
    }

    private static let pause = 0.002
    private let job: Job
    private var stopped: (() -> Void)?

    public init?(_ configuration: PlatformVideoEncoderConfiguration, encoders: PlatformMovieEncoders = MediaEncoders.movies()) {
        let format = PlatformMovieFormat(width: configuration.width, height: configuration.height, look: .init(), videoKilobits: configuration.bitRate / 1000, keyFrameInterval: configuration.keyFrameInterval)
        guard configuration.codec == .h264, let writer = PortableMovieWriter(configuration.output, format, encoders) else { return nil }
        job = Job(configuration, writer)
    }

    deinit { if job.end() { job.writer.cancel() } }

    public func start(on queue: DispatchQueue, cancelled: @escaping () -> Bool, next: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void) {
        guard job.start() else { return }
        let job = job
        var timeline = PlatformVideoEncodingTimeline()
        func finish(_ written: Bool) {
            guard job.end() else { return }
            if !written { job.writer.cancel() }
            completed(written)
        }
        func append(_ frame: PlatformVideoFrame, _ time: PlatformVideoTime) {
            guard job.isRunning, !cancelled() else { return finish(false) }
            switch job.writer.append(frame, at: time) {
            case .written: queue.async(execute: step)
            case .skipped: queue.asyncAfter(deadline: .now() + Self.pause) { append(frame, time) }
            case .failed: finish(false)
            }
        }
        func step() {
            guard job.isRunning, !cancelled() else { return finish(false) }
            switch next() {
            case let .image(image, time):
                guard image.width == job.configuration.width, image.height == job.configuration.height, timeline.append(time), let frame = PlatformVideoFrame(image) else { return finish(false) }
                append(frame, time)
            case let .finished(time):
                guard timeline.finish(time) else { return finish(false) }
                job.writer.finish(at: time) { written in queue.async { finish(written && !cancelled()) } }
            case .failed: finish(false)
            }
        }
        stopped = { queue.async { finish(false) } }
        queue.async(execute: step)
    }

    public func cancel() { stopped?() }
}
