import Foundation
import LoomCore
import SwiftSignalKit
import CallEngine
import class CallVideoCore.CallVideo

public protocol CallPictureMaking: AnyObject {
    func make(_ next: CallPicture?, for wanted: [Int: CGSize]) -> CallVideoPictures.Shown?
}

private final class MakerHolder {
    let maker: CallPictureMaking

    init(_ maker: CallPictureMaking) { self.maker = maker }
}

public final class CallVideoPictures: CallVideo {
    public typealias Frame = CallPicture

    public struct Shown {
        public let metrics: VideoMetrics
        public let pictures: [Int: LoomPixelImage]

        public init(metrics: VideoMetrics, pictures: [Int: LoomPixelImage]) {
            (self.metrics, self.pictures) = (metrics, pictures)
        }
    }

    private let queue = Queue(name: "CallVideoPictures")
    private let maker: QueueLocalObject<MakerHolder>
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

    public init(frames: Signal<Frame, NoError>, maker: @escaping () -> CallPictureMaking) {
        self.maker = QueueLocalObject(queue: queue, generate: { MakerHolder(maker()) })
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
        guard let shown = maker.unsafeGet()?.maker.make(waiting.swap(nil), for: wanted.with { $0 }), ready.swap(shown) == nil else { return }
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
