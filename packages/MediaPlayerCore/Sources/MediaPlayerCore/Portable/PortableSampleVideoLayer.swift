import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
import PlatformServices

final class PortableSampleVideoLayer: PlatformSampleVideoLayer {
    private final class Entry {
        let sample: MediaDecodeSampleBuffer
        let display: PlatformSampleDisplay
        var pixels: [UInt8]?

        init(_ sample: MediaDecodeSampleBuffer, _ display: PlatformSampleDisplay) { (self.sample, self.display) = (sample, display) }
    }

    static let capacity = 6
    static let decoding = DispatchQueue(label: "media.player.pixels", qos: .userInitiated)

    private let layer: LoomVideoLayer
    private let lock = NSLock()
    private var setClock: AnyObject?
    private var entries: [Entry] = []
    private var marks: [ObjectIdentifier: PlatformSampleDisplay] = [:]
    private var shown: (pixels: [UInt8], width: Int, height: Int)?
    private var waiting: (queue: DispatchQueue, block: () -> Void)?
    private var turn = 0
    private let schedule: (Double, @escaping () -> Void) -> Void

    init(_ layer: LoomVideoLayer, schedule: @escaping (Double, @escaping () -> Void) -> Void = PortableSampleVideoLayer.onTime()) {
        self.layer = layer
        self.schedule = schedule
        layer.onTransformChange = { [weak self] in self?.draw() }
    }

    static func onTime() -> (Double, @escaping () -> Void) -> Void {
        let timer = PlatformTimer(queue: .main)
        return { delay, action in
            timer.onFire = action
            timer.schedule(after: delay)
        }
    }

    var presented: ((MediaDecodeSampleBuffer) -> Void)?
    var clock: AnyObject? {
        get { lock.withLock { setClock } }
        set {
            lock.withLock { setClock = newValue }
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

    private func onMain(_ action: @escaping (PortableSampleVideoLayer) -> Void) {
        guard !Thread.isMainThread else { return action(self) }
        DispatchQueue.main.async { [weak self] in self.map(action) }
    }

    func enqueue(_ sample: AnyObject) {
        let display = lock.withLock { marks.removeValue(forKey: ObjectIdentifier(sample)) } ?? .normal
        guard let sample = sample as? MediaDecodeSampleBuffer, case let .video(buffer) = sample.content else { return }
        let entry = Entry(sample, display)
        lock.withLock { entries.append(entry) }
        guard display != .hidden else { return onMain { $0.advance() } }
        Self.decoding.async { [weak self] in
            let pixels = buffer.bgra(processors: ProcessInfo.processInfo.activeProcessorCount)
            DispatchQueue.main.async {
                entry.pixels = pixels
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
            $0.shown = nil
            $0.layer.contents = nil
        }
    }

    func stopRequestingMediaData() { lock.withLock { waiting = nil } }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        lock.withLock { waiting = (queue, block) }
        askForMore()
    }

    func advance() {
        let clock = clock as? PlatformMediaClock, now = clock?.seconds ?? -.infinity
        let (due, next, asked) = lock.withLock { () -> (Entry?, Entry?, Int) in
            turn += 1
            var due: Entry?
            while let next = entries.first, next.display != .normal || next.sample.position.seconds <= now {
                guard next.display == .hidden || next.pixels != nil else { break }
                entries.removeFirst()
                if next.display != .hidden { due = next }
            }
            return (due, entries.first, turn)
        }
        if let due, let pixels = due.pixels, case let .video(buffer) = due.sample.content {
            shown = (pixels, buffer.width, buffer.height)
            draw()
            presented?(due.sample)
        }
        askForMore()
        guard let clock, let next, next.display == .hidden || next.pixels != nil else { return }
        let rate = clock.rate, wait = rate > 0 ? min(0.1, max(0.001, (next.sample.position.seconds - now) / rate)) : 0.1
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
        guard let shown else { return }
        let turned = Self.turned(shown.pixels, width: shown.width, height: shown.height, by: layer.quarterTurns)
        layer.contents = LoomPixelImage(width: turned.width, height: turned.height, bytesPerRow: turned.width * 4, pixels: turned.pixels)
    }

    static func turned(_ pixels: [UInt8], width: Int, height: Int, by turns: Int) -> (pixels: [UInt8], width: Int, height: Int) {
        guard turns != 0 else { return (pixels, width, height) }
        let sideways = turns % 2 == 1, columns = sideways ? height : width, rows = sideways ? width : height
        var result = [UInt8](repeating: 0, count: pixels.count)
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                let source: (x: Int, y: Int)
                switch turns {
                case 1: source = (row, height - 1 - column)
                case 2: source = (width - 1 - column, height - 1 - row)
                default: source = (width - 1 - row, column)
                }
                let from = (source.y * width + source.x) * 4, to = (row * columns + column) * 4
                for part in 0 ..< 4 { result[to + part] = pixels[from + part] }
            }
        }
        return (result, columns, rows)
    }
}
