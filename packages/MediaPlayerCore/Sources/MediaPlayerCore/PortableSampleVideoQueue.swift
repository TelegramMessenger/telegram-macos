#if !canImport(AppKit)
import Foundation
import LoomUI
import MediaDecodeXPC
import PlatformServices

final class PortableSampleVideoQueue: PlatformSampleQueue {
    private static let capacity = 2

    private let display: LoomVideoLayer
    private let layer: PortableSampleVideoLayer
    private let requests = PortableSampleRequests()
    private let lock = NSLock()
    private var pending: [(buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay)] = []
    private var generation = 0
    private var isPumping = false
    private var isClosed = false
    private var appliedGeneration = 0
    private var newest: MediaTime?
    private var awaited: (buffer: MediaDecodeSampleBuffer, id: UInt32)?
    private var lastID: UInt32 = 0
    private var shownID: UInt32?

    init(_ display: LoomVideoLayer, layer: PortableSampleVideoLayer, clock: PortableMediaClock) {
        self.display = display
        self.layer = layer
        layer.presented = { [weak self] in self?.presented($0) }
        layer.clock = clock
    }

    var isReadyForMoreMediaData: Bool { lock.withLock { !isClosed && !requests.isOutdated && pending.count < Self.capacity } }

    var frameDisplay: PlatformVideoFrameDisplay<AnyObject> {
        PlatformVideoFrameDisplay(
            enqueue: { [weak self] in self?.enqueueAwaited($0) },
            displayedFrame: { [weak self] in (true, self?.lock.withLock { self?.shownID }) },
            isReadyForDisplay: { [weak self] in self?.display.contents != nil })
    }

    func enqueue(_ sample: AnyObject) {
        guard let sample = PortableSample.read(sample), PortableSample.picture(sample.buffer) != nil else { return }
        lock.withLock {
            guard !isClosed, !requests.isOutdated else { return }
            if sample.display == .normal {
                guard newest.map({ sample.buffer.position > $0 }) ?? true else { return }
                newest = sample.buffer.position
            }
            pending.append(sample)
            guard !isPumping else { return }
            isPumping = true
            DispatchQueue.main.async { self.pump() }
        }
    }

    func flush() {
        discard { $0.flush() }
    }

    func flushAndRemoveImage() {
        discard { $0.flushAndRemoveImage() }
    }

    func stopRequestingMediaData() {
        requests.stop()
    }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        guard !lock.withLock({ isClosed }) else { return }
        requests.request(on: queue, using: block)
        ask()
    }

    func clockChanged() {
        onMain { self.layer.advance() }
    }

    func close() {
        lock.withLock { isClosed = true }
        requests.stop()
        discard { $0.flush() }
    }

    private func enqueueAwaited(_ sample: AnyObject) -> UInt32? {
        guard let buffer = PortableSample.read(sample)?.buffer else { return nil }
        let id: UInt32 = lock.withLock {
            lastID &+= 1
            awaited = (buffer, lastID)
            return lastID
        }
        enqueue(sample)
        return id
    }

    private func presented(_ buffer: MediaDecodeSampleBuffer) {
        lock.withLock {
            guard let awaited, awaited.buffer === buffer else { return }
            shownID = awaited.id
            self.awaited = nil
        }
    }

    private func discard(_ flush: @escaping (PortableSampleVideoLayer) -> Void) {
        let generation: Int = lock.withLock {
            requests.flushed()
            self.generation += 1
            pending.removeAll()
            (awaited, newest) = (nil, nil)
            return self.generation
        }
        onMain {
            flush(self.layer)
            self.appliedGeneration = generation
            self.pump()
        }
    }

    private func pump() {
        lock.withLock { isPumping = false }
        while layer.isReadyForMoreMediaData {
            let next: (buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay)? = lock.withLock {
                guard !isClosed, appliedGeneration == generation, !pending.isEmpty else { return nil }
                return pending.removeFirst()
            }
            guard let next else { break }
            if next.display != .normal { layer.mark(next.buffer, display: next.display, resetsDecoder: false) }
            layer.enqueue(next.buffer)
        }
        if lock.withLock({ !pending.isEmpty }) {
            layer.requestMediaDataWhenReady(on: .main) { [weak self] in self?.pump() }
        } else {
            layer.stopRequestingMediaData()
        }
        ask()
    }

    private func ask() {
        requests.ask(while: { isReadyForMoreMediaData })
    }

    private func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread { body() } else { DispatchQueue.main.async(execute: body) }
    }
}
#endif
