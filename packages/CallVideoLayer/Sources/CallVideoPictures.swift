import Foundation
import LoomApp
import SwiftSignalKit
import CallParts
import class CallVideoCore.CallVideo

public final class CallVideoPictures: CallVideo {
    public typealias Frame = CallPicture

    private let queue = Queue(name: "CallVideoPictures")
    private let maker: QueueLocalObject<CallPictureMaker>
    private let waiting = Atomic<Frame?>(value: nil)
    private let ready = Atomic<CallPictureMaker.Shown?>(value: nil)
    private let wanted = Atomic<[Int: CGSize]>(value: [:])
    private let wantsBackdrop = Atomic<Bool>(value: false)
    private var watchers: [Int: (size: CGSize, show: (LoomPixelImage) -> Void, backdrop: ((LoomPixelImage) -> Void)?)] = [:]
    private var nextWatcher = 0
    private var newest: LoomPixelImage?
    private var newestBackdrop: LoomPixelImage?
    private var metricsObservers: [Int: () -> Void] = [:]
    private var nextObserver = 0
    private var frames: Disposable?

    public override var isPaused: Bool {
        didSet { if oldValue != isPaused { refresh() } }
    }

    public init(frames: Signal<Frame, NoError>) {
        maker = QueueLocalObject(queue: queue, generate: { .platform() })
        super.init()
        self.frames = frames.start(next: { [weak self] in self?.receive($0) })
    }

    deinit { frames?.dispose() }

    var isWatched: Bool { !watchers.isEmpty }

    public func watch(size: CGSize, backdrop: ((LoomPixelImage) -> Void)? = nil, show: @escaping (LoomPixelImage) -> Void) -> () -> Void {
        nextWatcher += 1
        let id = nextWatcher
        watchers[id] = (size, show, backdrop)
        newest.map(show)
        if let backdrop { newestBackdrop.map(backdrop) }
        refresh()
        return { [weak self] in
            if self?.watchers.removeValue(forKey: id) != nil { self?.refresh() }
        }
    }

    public func stopWatching() {
        guard !watchers.isEmpty else { return }
        watchers.removeAll()
        refresh()
    }

    public func observeMetrics(_ changed: @escaping () -> Void) -> () -> Void {
        nextObserver += 1
        let id = nextObserver
        metricsObservers[id] = changed
        return { [weak self] in self?.metricsObservers[id] = nil }
    }

    private func refresh() {
        _ = wanted.swap(isPaused ? [:] : watchers.mapValues(\.size))
        _ = wantsBackdrop.swap(!isPaused && watchers.values.contains { $0.backdrop != nil })
        queue.async { [weak self] in self?.convert() }
    }

    private func receive(_ frame: Frame) {
        guard waiting.swap(frame) == nil else { return }
        queue.async { [weak self] in self?.convert() }
    }

    private func convert() {
        guard let shown = maker.unsafeGet()?.make(waiting.swap(nil), for: wanted.with { $0 }, backdrop: wantsBackdrop.with { $0 }) else { return }
        var pending = false
        _ = ready.modify { older in
            pending = older != nil
            return shown.merged(over: older)
        }
        guard !pending else { return }
        DispatchQueue.main.async { [weak self] in self?.show() }
    }

    private func show() {
        guard let shown = ready.swap(nil) else { return }
        if videoMetrics != shown.metrics { (newest, newestBackdrop) = (nil, nil) }
        newest = shown.pictures.values.max { $0.width < $1.width } ?? newest
        newestBackdrop = shown.backdrop ?? newestBackdrop
        for (id, picture) in shown.pictures { watchers[id]?.show(picture) }
        if let backdrop = shown.backdrop { for watcher in watchers.values { watcher.backdrop?(backdrop) } }
        let changed = videoMetrics != shown.metrics
        videoMetrics = shown.metrics
        if changed { for observer in metricsObservers.values { observer() } }
    }
}
