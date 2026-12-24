#if !canImport(AVFoundation)
import Colors
import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import MediaDecodeXPC
import PlatformServices
import SwiftSignalKit
import TelegramMediaImages

public func videoFileScrubberThumbs(path: String, size: CGSize, count: Int) -> Signal<([LoomPixelImage], Bool), NoError> {
    Signal { subscriber in
        let frames = ScrubberFrames(path: path, size: size, count: count) { images, isComplete in
            subscriber.putNext((images, isComplete))
            if isComplete { subscriber.putCompletion() }
        }
        frames.start()
        return ActionDisposable { frames.cancel() }
    }
}

public func generatePlatformVideoScrubberThumbs(asset: AnyObject, composition: AnyObject, size: CGSize, count: Int) -> Signal<([LoomPixelImage], Bool), NoError>? {
    PortableVideoStills(asset: asset, composition: composition)?.scrubber(size: size, count: count, gradually: true, blur: true)
}

public func generatePlatformVideoAvatarPreview(asset: AnyObject, composition: AnyObject, highSize: CGSize, lowSize: CGSize, seconds: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
    PortableVideoStills(asset: asset, composition: composition)?.avatarPreview(highSize: highSize, lowSize: lowSize, at: seconds)
}

extension PortableVideoStills: @retroactive VideoThumbnailSource {
    public var duration: Time? { length.map { ($0.ticks, $0.timescale) } }

    public func thumbnailTime(at seconds: Double) -> Time? {
        PlatformVideoTime(seconds: seconds, timescale: 1_000_000_000).map { ($0.ticks, $0.timescale) }
    }

    public func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping Reply) -> () -> Void {
        let request = read(ticks: ticks, timescale: timescale, maximumSize: size) { tick, image in reply(tick, timescale, 0, image?.cgImage) }
        return { request.cancel() }
    }
}

private final class ScrubberFrames {
    private static let timescale: Int32 = 1000

    private let path: String
    private let size: CGSize
    private let count: Int
    private let report: ([LoomPixelImage], Bool) -> Void
    private let queue = DispatchQueue(label: "media.scrubber.frames", qos: .userInitiated)
    private let cancelled = Atomic(value: false)
    private var source: IsolatedVideoSource?
    private var images: [LoomPixelImage] = []
    private var isComplete = false

    init(path: String, size: CGSize, count: Int, report: @escaping ([LoomPixelImage], Bool) -> Void) {
        (self.path, self.size, self.count, self.report) = (path, size, count, report)
    }

    func start() {
        IsolatedVideoSource.open(path: path, isCancelled: { [cancelled] in cancelled.with { $0 } }) { [weak self] source in
            self?.queue.async { self?.begin(source) }
        }
    }

    func cancel() {
        _ = cancelled.swap(true)
        queue.async { [self] in
            source?.setOnAvailable(nil)
            source = nil
        }
    }

    private func begin(_ source: IsolatedVideoSource?) {
        guard !cancelled.with({ $0 }) else { return }
        guard let source, count > 0 else { return finish() }
        self.source = source
        source.setOnAvailable { [weak self] in self?.queue.async { self?.step() } }
        step()
    }

    private func step() {
        guard let source, !isComplete else { return }
        switch source.takeFrame(loop: false) {
        case .waiting: return
        case .end, .failed: return finish()
        case let .value(frame):
            guard let image = frame.image(info: source.info, maximumSize: size)?.cgImage else { return finish() }
            images.append(image)
        }
        guard images.count < count else { return finish() }
        report(images, false)
        let seconds = source.info.duration.seconds * Double(images.count) / Double(count)
        guard seconds.isFinite else { return finish() }
        source.seek(toTimestamp: MediaDecodeTimestamp(value: Int64(seconds * Double(Self.timescale)), timescale: Self.timescale))
        queue.async { [weak self] in self?.step() }
    }

    private func finish() {
        guard !isComplete else { return }
        isComplete = true
        source?.setOnAvailable(nil)
        source = nil
        report(images, true)
    }
}

extension MediaDecodeInfo {
    var displayTransform: CGAffineTransform {
        guard let matrix = displayMatrix else { return CGAffineTransform(rotationAngle: rotationRadians) }
        return CGAffineTransform(a: matrix.a, b: matrix.b, c: matrix.c, d: matrix.d, tx: matrix.tx, ty: matrix.ty)
    }
}
#endif
