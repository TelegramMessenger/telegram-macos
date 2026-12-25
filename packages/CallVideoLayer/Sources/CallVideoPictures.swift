#if canImport(Darwin)
import Foundation
import LoomCore
import PlatformMac
import SwiftSignalKit
import CallEngine
import class CallVideoCore.CallVideo

public final class CallVideoPictures: CallVideo {
    public typealias Frame = CallPicture

    fileprivate struct Shown {
        let metrics: VideoMetrics
        let pictures: [Int: LoomPixelImage]
    }

    private let queue = Queue(name: "CallVideoPictures")
    private let maker: QueueLocalObject<CallPictureMaker>
    private let waiting = Atomic<Frame?>(value: nil)
    private let ready = Atomic<Shown?>(value: nil)
    private let wanted = Atomic<[Int: CGSize]>(value: [:])
    private var watchers: [Int: (size: CGSize, show: (LoomPixelImage) -> Void)] = [:]
    private var nextWatcher = 0
    private var newest: LoomPixelImage?
    private var frames: Disposable?

    public override var isPaused: Bool {
        didSet { if oldValue != isPaused { refresh() } }
    }

    public init(frames: Signal<Frame, NoError>) {
        maker = QueueLocalObject(queue: queue, generate: { CallPictureMaker() })
        super.init()
        self.frames = frames.start(next: { [weak self] in self?.receive($0) })
    }

    deinit { frames?.dispose() }

    var isWatched: Bool { !watchers.isEmpty }

    public func watch(size: CGSize, show: @escaping (LoomPixelImage) -> Void) -> () -> Void {
        nextWatcher += 1
        let id = nextWatcher
        watchers[id] = (size, show)
        newest.map(show)
        refresh()
        return { [weak self] in
            self?.watchers[id] = nil
            self?.refresh()
        }
    }

    private func refresh() {
        _ = wanted.swap(isPaused ? [:] : watchers.mapValues(\.size))
        queue.async { [weak self] in self?.convert() }
    }

    private func receive(_ frame: Frame) {
        guard waiting.swap(frame) == nil else { return }
        queue.async { [weak self] in self?.convert() }
    }

    private func convert() {
        guard let shown = maker.unsafeGet()?.make(waiting.swap(nil), for: wanted.with { $0 }), ready.swap(shown) == nil else { return }
        DispatchQueue.main.async { [weak self] in self?.show() }
    }

    private func show() {
        guard let shown = ready.swap(nil) else { return }
        if videoMetrics != shown.metrics { newest = nil }
        videoMetrics = shown.metrics
        newest = shown.pictures.values.max { $0.width < $1.width } ?? newest
        for (id, picture) in shown.pictures { watchers[id]?.show(picture) }
    }
}

private final class CallPictureMaker {
    private struct Size: Hashable { let width, height: Int }

    private let pool = CallVideoPixelPool()
    private var pending: CallVideoPictures.Frame?
    private var pixels: CallVideoPixels?
    private var made: Set<Int> = []
    private var pictures: [Size: MacVideoPictures] = [:]

    func make(_ next: CallVideoPictures.Frame?, for wanted: [Int: CGSize]) -> CallVideoPictures.Shown? {
        pending = next ?? pending
        let isNew = pending != nil && (pixels == nil || !wanted.isEmpty)
        if isNew, let frame = pending {
            pending = nil
            guard let mapped = pool.pixels(of: frame) else { return nil }
            (pixels, made) = (mapped, [])
        }
        guard let pixels, isNew || !made.isSuperset(of: wanted.keys) else { return nil }
        made = Set(wanted.keys)
        var bySize: [Size: LoomPixelImage] = [:]
        var result: [Int: LoomPixelImage] = [:]
        for (id, size) in wanted {
            let fitted = Self.fitted(pixels.frame.resolution, covering: size)
            if bySize[fitted] == nil { bySize[fitted] = picture(of: pixels, fitted) }
            result[id] = bySize[fitted]
        }
        pictures = pictures.filter { bySize[$0.key] != nil }
        return .init(metrics: pixels.frame.metrics, pictures: result)
    }

    private func picture(of pixels: CallVideoPixels, _ size: Size) -> LoomPixelImage? {
        guard let buffer = pixels.buffer else { return pixels.software.flatMap { CallVideoFrame(pixelLayout: pixels.frame.pixelLayout)?.render($0) }?.cgImage }
        if pictures[size] == nil { pictures[size] = MacVideoPictures(width: size.width, height: size.height) }
        return pictures[size]?.picture(of: buffer)
    }

    private static func fitted(_ frame: CGSize, covering size: CGSize) -> Size {
        let scale = min(1, max(size.width / frame.width, size.height / frame.height))
        return Size(width: max(1, Int((frame.width * scale).rounded(.up))), height: max(1, Int((frame.height * scale).rounded(.up))))
    }
}
#endif
