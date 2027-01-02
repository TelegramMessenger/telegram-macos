import Foundation
import LottieRenderCore
import PlatformServices
import TelegramRust

protocol FakeLottieAnimation: AnyObject {
    var lottieTiming: (start: Int32, end: Int32, fps: Int32) { get }
    var lottieSize: (width: Int32, height: Int32) { get }
    func setColor(_ color: LottieColorValue)
    func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data?
}

func bigEndian<Value: FixedWidthInteger>(_ value: Value) -> Data {
    Data(stride(from: Value.bitWidth - 8, through: 0, by: -8).map { UInt8(truncatingIfNeeded: value >> $0) })
}

func openReply(_ id: Int64, start: Int32 = 0, end: Int32 = 30, fps: Int32 = 30, width: Int32 = 64, height: Int32 = 64) -> Data {
    [start, end, fps, width, height].reduce(bigEndian(id)) { $0 + bigEndian($1) }
}

func renderReply(_ frames: Data, duration: TimeInterval) -> Data {
    frames + bigEndian(UInt64(duration * 1e9))
}

final class FakeLottieHelper {
    private final class Instance {
        let animation: FakeLottieAnimation
        let lock = NSLock()
        var colors: [LottieColorValue] = []

        init(_ animation: FakeLottieAnimation) { self.animation = animation }
    }

    private let lock = NSLock()
    private var instances: [Int64: Instance] = [:]
    private let load: (String) -> FakeLottieAnimation?
    private let clock: () -> TimeInterval

    init(load: @escaping (String) -> FakeLottieAnimation?, clock: @escaping () -> TimeInterval = { 0 }) {
        self.load = load
        self.clock = clock
    }

    var instanceCount: Int { lock.withLock { instances.count } }

    func answer(_ request: IsolatedHelperRequest) -> Result<Data, IsolatedFailureCode> {
        let body = Data(request.payload)
        guard let operation = LottieOperation(request.operation), var row = LottieRow.request(operation, body) else { return .failure(.malformedInput) }
        switch operation {
        case .open:
            let options = Int(row.u32()!), input = Int(row.u32()!)
            return open(body.dropFirst(8 + options).prefix(input), options: body.dropFirst(4).prefix(options))
        case .render:
            let id = Int64(bitPattern: row.u64()!)
            let numbers = (0 ..< 6).map { _ in Int32(bitPattern: row.u32()!) }
            let colors = (0 ..< row.u32()!).map { _ -> LottieColorValue in
                let start = Int(row.u32()!), length = Int(row.u32()!)
                return LottieColorValue(keyPath: String(decoding: body.dropFirst(start).prefix(length), as: UTF8.self), red: row.f64()!, green: row.f64()!, blue: row.f64()!)!
            }
            let batch = LottieFrameBatch(frame: numbers[0], count: numbers[1], step: numbers[2], width: numbers[3], height: numbers[4], bytesPerRow: numbers[5])!
            guard let instance = lock.withLock({ instances[id] }) else { return .failure(.malformedInput) }
            return instance.lock.withLock {
                if instance.colors != colors {
                    colors.forEach(instance.animation.setColor)
                    instance.colors = colors
                }
                return render(instance.animation, batch)
            }
        case .close:
            let id = Int64(bitPattern: row.u64()!)
            return lock.withLock { instances.removeValue(forKey: id) } == nil ? .failure(.malformedInput) : .success(Data())
        case .identify:
            var kind: UInt8 = 0
            let prefix = Array(body.dropFirst(4))
            guard telegram_frame_source_kind(0, prefix, prefix.count, &kind, 1) == TELEGRAM_RUST_DONE else { return .failure(.unsupportedInput) }
            return .success(Data([kind]))
        default:
            return .success(Data())
        }
    }

    private func open(_ input: Data, options: Data) -> Result<Data, IsolatedFailureCode> {
        guard let settings = try? JSONDecoder().decode(LottieRenderOptions.self, from: options), settings.isValid else { return .failure(.malformedInput) }
        guard input.count <= settings.maximumOutputSize, let text = String(data: input, encoding: .utf8), let animation = load(text) else {
            return .failure(.malformedInput)
        }
        let timing = animation.lottieTiming, size = animation.lottieSize
        let id = Int64.random(in: 1 ... Int64.max)
        lock.withLock { instances[id] = Instance(animation) }
        return .success(openReply(id, start: timing.start, end: timing.end, fps: timing.fps, width: size.width, height: size.height))
    }

    private func render(_ animation: FakeLottieAnimation, _ batch: LottieFrameBatch) -> Result<Data, IsolatedFailureCode> {
        let timing = animation.lottieTiming
        guard batch.fits(start: timing.start, end: timing.end) else { return .failure(.unsupportedInput) }
        let started = clock()
        var frames = Data()
        let isComplete = batch.render(start: timing.start, end: timing.end) { index, _ in
            guard let frame = animation.renderedFrame(index, width: batch.width, height: batch.height, bytesPerRow: batch.bytesPerRow) else { return false }
            frames.append(frame)
            return true
        }
        return isComplete ? .success(renderReply(frames, duration: clock() - started)) : .failure(.internalError)
    }
}
