import Foundation
import LottieRenderCore
import PlatformServices
import TelegramRust

package protocol LottieAnimationRendering: AnyObject {
    var lottieTiming: (start: Int32, end: Int32, fps: Int32) { get }
    var lottieSize: (width: Int32, height: Int32) { get }
    func setColor(_ color: LottieColorValue)
    func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data?
}

package final class LottieHelperCore {
    private final class Instance {
        let animation: LottieAnimationRendering
        let lock = NSLock()
        var colors: [LottieColorValue] = []

        init(_ animation: LottieAnimationRendering) { self.animation = animation }
    }

    private let lock = NSLock()
    private var instances = LottieInstances<Instance>()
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
        case let .render(id, batch, colors):
            guard let instance = lock.withLock({ instances[id] }) else { return .failure(.malformedInput) }
            return instance.lock.withLock {
                if instance.colors != colors {
                    colors.forEach(instance.animation.setColor)
                    instance.colors = colors
                }
                return render(instance.animation, batch, isCancelled)
            }
        case let .close(id):
            return lock.withLock { instances.close(id) } == nil ? .failure(.malformedInput) : .success(Data())
        case .warmUp: return .success(Data())
        case let .identify(prefix):
            var kind: UInt8 = 0
            guard telegram_frame_source_kind(0, Array(prefix), prefix.count, &kind, 1) == TELEGRAM_RUST_DONE else { return .failure(.unsupportedInput) }
            return .success(Data([kind]))
        #if DEBUG
        case .bootstrapStatus:
            return .failure(.unsupportedInput)
        #endif
        }
    }

    private func open(_ input: Data, options: Data) -> Result<Data, IsolatedFailureCode> {
        guard let settings = try? JSONDecoder().decode(LottieRenderOptions.self, from: options), settings.isValid else { return .failure(.malformedInput) }
        guard lock.withLock({ instances.beginOpen() }) else { return .failure(.resourceLimit) }
        let animation = prepareLottieInput(input, options: settings, inflateGzip: inflateGzip).flatMap(load)
        let timing = animation?.lottieTiming, size = animation?.lottieSize
        let isValid = timing.map { LottieRenderLimits.isValidTiming(start: $0.start, end: $0.end, fps: $0.fps) } == true
            && size.map { LottieRenderLimits.isValidDimensions(width: $0.width, height: $0.height) } == true
        let id = lock.withLock { instances.finishOpen(isValid ? animation.map(Instance.init) : nil) }
        guard let id, let timing, let size,
              let reply = LottieIsolatedAnimation(id: id, start: timing.start, end: timing.end, fps: timing.fps, width: size.width, height: size.height) else {
            return .failure(animation == nil ? .malformedInput : .unsupportedInput)
        }
        return .success(reply.encode())
    }

    private func render(_ animation: LottieAnimationRendering, _ batch: LottieFrameBatch, _ isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        let timing = animation.lottieTiming
        guard batch.fits(start: timing.start, end: timing.end) else { return .failure(.unsupportedInput) }
        let started = clock()
        var frames = Data()
        let isComplete = batch.render(start: timing.start, end: timing.end) { index, _ in
            guard !isCancelled(), let frame = animation.renderedFrame(index, width: batch.width, height: batch.height, bytesPerRow: batch.bytesPerRow),
                  frame.count == batch.frameByteCount else { return false }
            if frames.isEmpty { frames.reserveCapacity(batch.byteCount + LottieRenderReply.timingBytes) }
            frames.append(frame)
            return true
        }
        if isCancelled() { return .failure(.cancelled) }
        guard isComplete else { return .failure(.internalError) }
        return .success(LottieRenderReply.encode(frames, duration: clock() - started))
    }
}
