import Foundation
import PlatformServices

public struct LottieIsolatedAnimation: Hashable {
    public let id: Int64
    public let start: Int32
    public let end: Int32
    public let fps: Int32
}

public struct LottieRenderedFrames {
    public let frames: [Data]
    public let duration: TimeInterval

    public var isSlow: Bool { duration > LottieRenderLimits.slowFrame * Double(frames.count) }
}

public final class LottieIsolatedClient {
    public typealias Completion<Value> = (Result<Value, IsolatedServiceError>) -> Void

    private let service: () -> IsolatedService
    private let lock = NSLock()
    private var live: Set<LottieIsolatedAnimation> = []

    public init(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.lottieRender) }) {
        self.service = service
    }

    public func isLive(_ animation: LottieIsolatedAnimation) -> Bool { lock.withLock { live.contains(animation) } }

    public func open(_ input: Data, options: LottieRenderOptions = LottieRenderOptions(), timeout: TimeInterval = LottieRenderLimits.renderWatchdog,
                     completion: @escaping Completion<LottieIsolatedAnimation>) {
        guard options.isValid, let encoded = try? JSONEncoder().encode(options) else { return completion(.failure(.invalidRequest)) }
        submit(.open(input: input, options: encoded), timeout: timeout, for: nil) { [weak self] result in
            completion(result.flatMap { body in
                guard let reply = LottieOpenReply(body) else { return .failure(.invalidReply) }
                let animation = LottieIsolatedAnimation(id: reply.id, start: reply.start, end: reply.end, fps: reply.fps)
                guard self?.lock.withLock({ self?.live.insert(animation).inserted }) == true else { return .failure(.invalidReply) }
                return .success(animation)
            })
        }
    }

    public func setColor(_ animation: LottieIsolatedAnimation, keyPath: String, red: Double, green: Double, blue: Double,
                         timeout: TimeInterval = LottieRenderLimits.renderWatchdog, completion: @escaping Completion<Void> = { _ in }) {
        submit(.setColor(id: animation.id, keyPath: keyPath, red: red, green: green, blue: blue), timeout: timeout, for: animation) {
            completion($0.map { _ in })
        }
    }

    public func render(_ animation: LottieIsolatedAnimation, frame: Int32, count: Int32, step: Int32, width: Int32, height: Int32,
                       bytesPerRow: Int32, timeout: TimeInterval = LottieRenderLimits.renderWatchdog,
                       completion: @escaping Completion<LottieRenderedFrames>) {
        let request = LottiePayload.render(id: animation.id, frame: frame, count: count, step: step, width: width, height: height, bytesPerRow: bytesPerRow)
        guard let batch = request.batch, batch.fits(start: animation.start, end: animation.end) else { return completion(.failure(.invalidRequest)) }
        submit(request, timeout: timeout, for: animation) { result in
            completion(result.flatMap { body in
                LottieRenderReply(body, batch: batch).map { .success(LottieRenderedFrames(frames: $0.frames, duration: $0.duration)) } ?? .failure(.invalidReply)
            })
        }
    }

    public func close(_ animation: LottieIsolatedAnimation, completion: @escaping Completion<Void> = { _ in }) {
        guard lock.withLock({ live.remove(animation) }) != nil else { return completion(.failure(.invalidRequest)) }
        submit(.close(id: animation.id), timeout: LottieRenderLimits.renderWatchdog, for: nil) { completion($0.map { _ in }) }
    }

    private func submit(_ payload: LottiePayload, timeout: TimeInterval, for animation: LottieIsolatedAnimation?, completion: @escaping Completion<Data>) {
        guard let (operation, body) = payload.encode(), animation.map(isLive) ?? true else { return completion(.failure(.invalidRequest)) }
        service().submit(operation.id, payload: body, timeout: timeout) { [weak self] result in
            if case let .failure(error) = result { self?.forget(after: error, animation) }
            completion(result)
        }
    }

    private func forget(after error: IsolatedServiceError, _ animation: LottieIsolatedAnimation?) {
        lock.withLock {
            switch error {
            case .connectionLost, .timeLimitExceeded, .invalidReply, .protocolViolation, .unavailable:
                live.removeAll()
            case .rejected(.malformedInput), .rejected(.unsupportedInput):
                animation.map { _ = live.remove($0) }
            default:
                break
            }
        }
    }
}
