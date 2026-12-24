#if !canImport(AppKit)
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
    private static let decoding = DispatchQueue(label: "media.player.pixels", qos: .userInitiated)

    private let layer: LoomVideoLayer
    private var entries: [Entry] = []
    private var marks: [ObjectIdentifier: PlatformSampleDisplay] = [:]
    private var shown: (pixels: [UInt8], width: Int, height: Int)?
    private var waiting: (queue: DispatchQueue, block: () -> Void)?
    private var turn = 0
    private let schedule: (Double, @escaping () -> Void) -> Void

    init(_ layer: LoomVideoLayer, schedule: @escaping (Double, @escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }) {
        self.layer = layer
        self.schedule = schedule
        layer.onTransformChange = { [weak self] in self?.draw() }
    }

    var clock: AnyObject? { didSet { advance() } }
    var gravity = PlatformSampleGravity.resize {
        didSet {
            switch gravity {
            case .resize: layer.contentsGravity = .resize
            case .resizeAspect: layer.contentsGravity = .resizeAspect
            case .resizeAspectFill: layer.contentsGravity = .resizeAspectFill
            }
        }
    }
    var preventsCapture = false
    let hasFailed = false
    let isMainThreadOnly = true
    var isReadyForMoreMediaData: Bool { entries.count < Self.capacity }
    var clockSeconds: Double { (clock as? PlatformMediaClock)?.seconds ?? 0 }

    func mark(_ sample: AnyObject, display: PlatformSampleDisplay, resetsDecoder: Bool) { marks[ObjectIdentifier(sample)] = display }

    func show(_ sample: AnyObject) {
        mark(sample, display: .immediate, resetsDecoder: false)
        enqueue(sample)
    }

    func enqueue(_ sample: AnyObject) {
        let display = marks.removeValue(forKey: ObjectIdentifier(sample)) ?? .normal
        guard let sample = sample as? MediaDecodeSampleBuffer, case let .video(buffer) = sample.content else { return }
        let entry = Entry(sample, display)
        entries.append(entry)
        guard display != .hidden else { return advance() }
        Self.decoding.async { [weak self] in
            let pixels = buffer.bgra()
            DispatchQueue.main.async {
                entry.pixels = pixels
                self?.advance()
            }
        }
    }

    func flush() {
        entries.removeAll()
        marks.removeAll()
        turn += 1
    }

    func flushAndRemoveImage() {
        flush()
        shown = nil
        layer.contents = nil
    }

    func stopRequestingMediaData() { waiting = nil }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        waiting = (queue, block)
        askForMore()
    }

    func advance() {
        turn += 1
        let clock = clock as? PlatformMediaClock
        guard let now = clock?.seconds ?? (entries.first?.display == .immediate ? -.infinity : nil) else { return }
        var due: Entry?
        while let next = entries.first, next.display != .normal || next.sample.position.seconds <= now {
            guard next.display == .hidden || next.pixels != nil else { break }
            entries.removeFirst()
            if next.display != .hidden { due = next }
        }
        if let due, let pixels = due.pixels, case let .video(buffer) = due.sample.content {
            shown = (pixels, buffer.width, buffer.height)
            draw()
        }
        askForMore()
        guard let clock, let next = entries.first, next.display == .hidden || next.pixels != nil else { return }
        let rate = clock.rate, wait = rate > 0 ? min(0.1, max(0.001, (next.sample.position.seconds - now) / rate)) : 0.1, asked = turn
        schedule(wait) { [weak self] in
            guard let self, self.turn == asked else { return }
            self.advance()
        }
    }

    private func askForMore() {
        guard isReadyForMoreMediaData, let waiting else { return }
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
#endif
