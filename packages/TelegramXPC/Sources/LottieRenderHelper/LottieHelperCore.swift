import Foundation
import LottieRenderCore
import PlatformServices

package protocol LottieAnimationRendering: AnyObject {
    var lottieTiming: (start: Int32, end: Int32, fps: Int32) { get }
    func setColor(keyPath: String, red: Double, green: Double, blue: Double)
    func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data?
}

package final class LottieHelperCore {
    private let lock = NSLock()
    private var instances = LottieInstances<LottieAnimationRendering>()
    private let load: (String) -> LottieAnimationRendering?
    private let inflateGzip: (Data, Int) -> Data?
    private let clock: () -> TimeInterval

    package init(load: @escaping (String) -> LottieAnimationRendering?, inflateGzip: @escaping (Data, Int) -> Data?,
                 clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.load = load
        self.inflateGzip = inflateGzip
        self.clock = clock
    }

    package var instanceCount: Int { lock.withLock { instances.count } }

    package func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool = { false }) -> Result<Data, IsolatedFailureCode> {
        guard let operation = LottieOperation(request.operation), let payload = LottiePayload(operation, body: request.payload) else {
            return .failure(.malformedInput)
        }
        switch payload {
        case let .open(input, options):
            return open(input, options: options)
        case let .setColor(id, keyPath, red, green, blue):
            guard let animation = animation(id) else { return .failure(.malformedInput) }
            animation.setColor(keyPath: keyPath, red: min(max(red, 0), 1), green: min(max(green, 0), 1), blue: min(max(blue, 0), 1))
            return .success(Data())
        case let .render(id, _, _, _, width, height, bytesPerRow):
            guard let animation = animation(id), let batch = payload.batch else { return .failure(.malformedInput) }
            return render(animation, batch: batch, width: width, height: height, bytesPerRow: bytesPerRow, isCancelled: isCancelled)
        case let .close(id):
            return lock.withLock { instances.close(id) } == nil ? .failure(.malformedInput) : .success(Data())
        }
    }

    private func animation(_ id: Int64) -> LottieAnimationRendering? { lock.withLock { instances[id] } }

    private func open(_ input: Data, options: Data) -> Result<Data, IsolatedFailureCode> {
        guard let settings = options.isEmpty ? LottieRenderOptions() : try? JSONDecoder().decode(LottieRenderOptions.self, from: options),
              settings.isValid else { return .failure(.malformedInput) }
        guard let token = lock.withLock({ instances.beginOpen() }) else { return .failure(.resourceLimit) }
        let animation = prepareLottieInput(input, options: settings, inflateGzip: inflateGzip).flatMap(load)
        let timing = animation?.lottieTiming
        let valid = timing.map { LottieRenderLimits.isValidTiming(start: $0.start, end: $0.end, fps: $0.fps) } ?? false
        let id = lock.withLock { instances.finishOpen(token) { valid ? animation : nil } }
        guard let id, let timing, let reply = LottieOpenReply(id: id, start: timing.start, end: timing.end, fps: timing.fps) else {
            return .failure(animation == nil ? .malformedInput : .unsupportedInput)
        }
        return .success(reply.encode())
    }

    private func render(_ animation: LottieAnimationRendering, batch: LottieFrameBatch, width: Int32, height: Int32, bytesPerRow: Int32,
                        isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        let timing = animation.lottieTiming
        guard batch.fits(start: timing.start, end: timing.end) else { return .failure(.unsupportedInput) }
        let started = clock()
        var frames = Data()
        frames.reserveCapacity(batch.byteCount + 8)
        let rendered = batch.render(start: timing.start, end: timing.end) { index, _ in
            guard !isCancelled(), let frame = animation.renderedFrame(index, width: width, height: height, bytesPerRow: bytesPerRow),
                  frame.count == batch.frameByteCount else { return false }
            frames.append(frame)
            return true
        }
        if isCancelled() { return .failure(.cancelled) }
        guard Int(rendered) == batch.frameCount else { return .failure(.internalError) }
        return .success(LottieRenderReply.encode(frames, duration: clock() - started))
    }
}
