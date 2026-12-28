import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
import PlatformServices

final class PortableSampleVideoLayer: PlatformSampleVideoLayer {
    private final class Entry {
        let sample: MediaDecodeSampleBuffer
        let display: PlatformSampleDisplay
        var picture: Picture?

        init(_ sample: MediaDecodeSampleBuffer, _ display: PlatformSampleDisplay) { (self.sample, self.display) = (sample, display) }
    }

    private struct Picture {
        let pixels: [UInt8]
        let width: Int
        let height: Int
        let turns: Int

        init(_ buffer: MediaPlaneBuffer, turnedBy change: Int, to turns: Int) {
            pixels = buffer.bgra(processors: ProcessInfo.processInfo.activeProcessorCount, turns: change)
            (width, height) = change % 2 == 0 ? (buffer.width, buffer.height) : (buffer.height, buffer.width)
            self.turns = turns
        }

        func turned(to turns: Int) -> Picture {
            guard turns != self.turns, let buffer = MediaPlaneBuffer(format: .bgra, width: width, height: height, bytes: pixels) else { return self }
            return Picture(buffer, turnedBy: turns - self.turns, to: turns)
        }
    }

    static let capacity = 6
    static let decoding = DispatchQueue(label: "media.player.pixels", qos: .userInitiated)

    private let layer: LoomVideoLayer
    private let lock = NSLock()
    private var source: (clock: AnyObject?, observation: PlatformObservation?) = (nil, nil)
    private var entries: [Entry] = []
    private var marks: [ObjectIdentifier: PlatformSampleDisplay] = [:]
    private var shown: Picture?
    private var turns: Int
    private var waiting: (queue: DispatchQueue, block: () -> Void)?
    private var turn = 0
    private let schedule: (Double, @escaping () -> Void) -> Void

    init(_ layer: LoomVideoLayer, schedule: @escaping (Double, @escaping () -> Void) -> Void = PortableSampleVideoLayer.onTime()) {
        self.layer = layer
        self.schedule = schedule
        turns = layer.quarterTurns
        layer.onTransformChange = { [weak self] in
            guard let self else { return }
            lock.withLock { self.turns = self.layer.quarterTurns }
            draw()
        }
    }

    static func onTime() -> (Double, @escaping () -> Void) -> Void {
        let timer = PlatformTimer(queue: .main)
        return { delay, action in
            timer.onFire = action
            timer.schedule(after: delay)
        }
    }

    var presented: ((MediaDecodeSampleBuffer) -> Void)?
    private var readinessChanged: (() -> Void)?
    var isReadyForDisplay: Bool { shown != nil }

    func observeDisplayReadiness(_ changed: @escaping () -> Void) -> PlatformObservation {
        readinessChanged = changed
        return PlatformBlockObservation { [weak self] in self?.readinessChanged = nil }
    }

    var clock: AnyObject? {
        get { lock.withLock { source.clock } }
        set {
            let observation = (newValue as? PlatformMediaClock)?.observe { [weak self] in self?.onMain { $0.advance() } }
            lock.withLock { source = (newValue, observation) }
            onMain { $0.advance() }
        }
    }
    var gravity = PlatformSampleGravity.resize {
        didSet {
            let next: LoomLayerGravity
            switch gravity {
            case .resize: next = .resize
            case .resizeAspect: next = .resizeAspect
            case .resizeAspectFill: next = .resizeAspectFill
            }
            onMain { $0.layer.contentsGravity = next }
        }
    }
    var preventsCapture = false
    let hasFailed = false
    var isReadyForMoreMediaData: Bool { lock.withLock { entries.count < Self.capacity } }
    var clockSeconds: Double { (clock as? PlatformMediaClock)?.seconds ?? 0 }

    func mark(_ sample: AnyObject, display: PlatformSampleDisplay, resetsDecoder: Bool) { lock.withLock { marks[ObjectIdentifier(sample)] = display } }

    func onMain(_ action: @escaping (PortableSampleVideoLayer) -> Void) {
        guard !Thread.isMainThread else { return action(self) }
        DispatchQueue.main.async { [weak self] in self.map(action) }
    }

    func enqueue(_ sample: AnyObject) {
        let display = lock.withLock { marks.removeValue(forKey: ObjectIdentifier(sample)) } ?? .normal
        guard let sample = sample as? MediaDecodeSampleBuffer, case let .video(buffer) = sample.content else { return }
        let entry = Entry(sample, display)
        let turns = lock.withLock {
            entries.append(entry)
            return self.turns
        }
        guard display != .hidden else { return onMain { $0.advance() } }
        Self.decoding.async { [weak self] in
            let picture = Picture(buffer, turnedBy: turns, to: turns)
            DispatchQueue.main.async {
                entry.picture = picture
                self?.advance()
            }
        }
    }

    func flush() {
        lock.withLock {
            entries.removeAll()
            marks.removeAll()
            turn += 1
        }
    }

    func flushAndRemoveImage() {
        flush()
        onMain {
            let wasReady = $0.isReadyForDisplay
            $0.shown = nil
            $0.layer.contents = nil
            if wasReady { $0.readinessChanged?() }
        }
    }

    func stopRequestingMediaData() { lock.withLock { waiting = nil } }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        lock.withLock { waiting = (queue, block) }
        askForMore()
    }

    func advance() {
        let (clock, observed) = lock.withLock { (source.clock as? PlatformMediaClock, source.observation != nil) }
        let rate = clock?.rate, now = clock?.seconds ?? -.infinity
        let (due, next, asked) = lock.withLock { () -> (Entry?, Entry?, Int) in
            turn += 1
            var due: Entry?
            while let next = entries.first, next.display != .normal || next.sample.position.seconds <= now {
                guard next.display == .hidden || next.picture != nil else { break }
                entries.removeFirst()
                if next.display != .hidden { due = next }
            }
            return (due, entries.first, turn)
        }
        if let due, let picture = due.picture {
            let first = shown == nil
            shown = picture
            draw()
            if first { readinessChanged?() }
            presented?(due.sample)
        }
        askForMore()
        guard let rate, let next, next.display == .hidden || next.picture != nil, rate > 0 || !observed else { return }
        let wait = rate > 0 ? min(0.1, max(0.001, (next.sample.position.seconds - now) / rate)) : 0.1
        schedule(wait) { [weak self] in
            guard let self, self.lock.withLock({ self.turn == asked }) else { return }
            self.advance()
        }
    }

    private func askForMore() {
        guard isReadyForMoreMediaData, let waiting = lock.withLock({ waiting }) else { return }
        waiting.queue.async(execute: waiting.block)
    }

    private func draw() {
        guard let picture = shown?.turned(to: layer.quarterTurns) else { return }
        shown = picture
        layer.contents = LoomPixelImage(width: picture.width, height: picture.height, bytesPerRow: picture.width * 4, pixels: picture.pixels)
    }
}
