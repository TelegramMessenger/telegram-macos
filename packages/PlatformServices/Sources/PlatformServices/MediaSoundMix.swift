import Foundation

private struct MediaSoundFilter {
    private static let phases = 512
    private static let zeroCrossings = 16
    private static let sharpness = 9.0
    let half: Int
    private let table: [Float]

    init(step: Double) {
        let cutoff = 0.96 * min(1, 1 / step), reach = Double(Self.zeroCrossings) * max(1, step)
        let half = Int(reach.rounded(.up))
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0, k = 1.0
            while term > sum * 1e-12 {
                term *= x * x / 4 / (k * k)
                sum += term
                k += 1
            }
            return sum
        }
        let edge = bessel(Self.sharpness)
        table = (0 ... Self.phases).flatMap { phase -> [Float] in
            let shift = Double(phase) / Double(Self.phases)
            let taps = (1 - half ... half).map { index -> Double in
                let x = Double(index) - shift, inside = 1 - x * x / (reach * reach)
                guard inside > 0 else { return 0 }
                let angle = x * cutoff * .pi
                return (angle == 0 ? 1 : sin(angle) / angle) * bessel(Self.sharpness * inside.squareRoot()) / edge
            }
            let sum = taps.reduce(0, +)
            return taps.map { Float($0 / sum) }
        }
        self.half = half
    }

    func sample(_ samples: [Float], at center: Int, fraction: Double, channel: Int, channels: Int) -> Float {
        let place = fraction * Double(Self.phases), phase = min(Int(place), Self.phases - 1), blend = Float(place - Double(phase))
        let width = half * 2, a = phase * width, b = a + width
        var sum: Float = 0, index = (center + 1 - half) * channels + channel
        for tap in 0 ..< width {
            sum += samples[index] * (table[a + tap] + (table[b + tap] - table[a + tap]) * blend)
            index += channels
        }
        return sum
    }

    func sampleStereo(_ samples: [Float], at center: Int, fraction: Double) -> (Float, Float) {
        let place = fraction * Double(Self.phases), phase = min(Int(place), Self.phases - 1), blend = Float(place - Double(phase))
        let width = half * 2, a = phase * width, b = a + width
        var left: Float = 0, right: Float = 0, index = (center + 1 - half) * 2
        for tap in 0 ..< width {
            let weight = table[a + tap] + (table[b + tap] - table[a + tap]) * blend
            left += samples[index] * weight
            right += samples[index + 1] * weight
            index += 2
        }
        return (left, right)
    }
}

private final class MediaSoundWindow {
    let segment: MediaSegment
    let channels: Int
    let rate: Int
    private let reader: PlatformMediaSoundReader
    private(set) var first = 0
    private(set) var samples: [Float] = []
    private var later: (start: Int, samples: [Float])?
    private var isOpen = false
    private var hasEnded = false

    init(_ segment: MediaSegment, _ decoder: PlatformMediaDecoding) throws {
        guard case let .sound(index, rate, channels) = segment.kind, let reader = decoder.openSound(of: segment.url, index: index) else { throw MediaDecodingFailure() }
        (self.segment, self.rate, self.channels, self.reader) = (segment, rate, channels, reader)
    }

    func load(_ range: Range<Int>) throws {
        if !isOpen || range.lowerBound < first {
            let start = Double(max(0, range.lowerBound)) / Double(rate)
            guard let time = PlatformVideoTime(seconds: start, timescale: MediaTicks.scale), reader.seek(to: time) else { throw MediaDecodingFailure() }
            (first, samples, later, isOpen, hasEnded) = (range.lowerBound, [], nil, true, false)
        }
        let spare = min(range.lowerBound - first, samples.count / channels)
        if spare > 0 { samples.removeFirst(spare * channels) }
        first = range.lowerBound
        while first + samples.count / channels < range.upperBound, !hasEnded { try read(before: range.upperBound) }
        let missing = range.count * channels - samples.count
        if missing > 0 { samples += repeatElement(0, count: missing) }
    }

    private func read(before limit: Int) throws {
        guard let part = try later ?? next() else {
            hasEnded = true
            return
        }
        let end = first + samples.count / channels
        later = part.start < limit ? nil : part
        if part.start > end { samples += repeatElement(0, count: (min(part.start, limit) - end) * channels) }
        if later == nil { samples += part.samples.dropFirst(max(0, end - part.start) * channels) }
    }

    private func next() throws -> (start: Int, samples: [Float])? {
        switch reader.read() {
        case .ended: return nil
        case .failed: throw MediaDecodingFailure()
        case let .next(sound):
            guard sound.samples.count.isMultiple(of: channels) else { throw MediaDecodingFailure() }
            return (Int((MediaTicks(sound.time).seconds * Double(rate)).rounded()), sound.samples)
        }
    }
}

final class MediaSoundMix {
    static let block = 8192
    let rate: Int
    let channels: Int
    let count: Int
    private let composition: PortableMediaComposition
    private let decoder: PlatformMediaDecoding
    private var windows: [Int32: (index: Int, value: MediaSoundWindow)] = [:]
    private var filters: [Int: MediaSoundFilter] = [:]
    private(set) var position: Int

    init?(_ composition: PortableMediaComposition, _ decoder: PlatformMediaDecoding, channels: Int, rate: Int? = nil, range: MediaSpan? = nil) {
        let rates = composition.sounds.flatMap(\.segments).compactMap { segment -> Int? in
            if case let .sound(_, rate, _) = segment.kind { return rate } else { return nil }
        }
        guard (1 ... 2).contains(channels), let rate = rate ?? rates.max(), rate > 0 else { return nil }
        (self.composition, self.decoder, self.channels, self.rate) = (composition, decoder, channels, rate)
        let end = composition.sounds.map(\.end).max() ?? .zero
        count = Int(((range.map { min($0.end, end) } ?? end).seconds * Double(rate) - 0.000_01).rounded(.up))
        position = range.map { Self.sample($0.start, rate) } ?? 0
    }

    static func sample(_ time: MediaTicks, _ rate: Int) -> Int { Int((time.seconds * Double(rate) + 0.000_01).rounded()) }

    func read(_ maximum: Int = MediaSoundMix.block) throws -> [Float]? {
        let end = min(count, position + maximum)
        guard end > position else { return nil }
        var mixed = [Float](repeating: 0, count: (end - position) * channels)
        for track in composition.sounds {
            let volume = composition.volume(of: track.id)
            guard volume != 0 else { continue }
            for (index, segment) in track.segments.enumerated() {
                let start = max(position, Self.sample(segment.span.start, rate))
                let part = start ..< max(start, min(end, Self.sample(segment.span.end, rate)))
                guard !part.isEmpty else { continue }
                let window: MediaSoundWindow
                if let open = windows[track.id], open.index == index {
                    window = open.value
                } else {
                    window = try MediaSoundWindow(segment, decoder)
                    windows[track.id] = (index, window)
                }
                try add(window, part, volume, to: &mixed)
            }
        }
        position = end
        return mixed
    }

    private func add(_ window: MediaSoundWindow, _ range: Range<Int>, _ volume: Float, to mixed: inout [Float]) throws {
        let source = window.channels, segment = window.segment, step = Double(window.rate) / Double(rate)
        let offset = (segment.source - segment.span.start).seconds * Double(window.rate)
        func place(_ index: Int) -> Double { max(0, Double(index) * step + offset) }
        func emit(_ index: Int, _ left: Float, _ right: Float) {
            let target = (index - position) * channels
            if channels == source {
                mixed[target] += left * volume
                if channels == 2 { mixed[target + 1] += right * volume }
            } else if channels == 2 {
                mixed[target] += left * volume
                mixed[target + 1] += left * volume
            } else {
                mixed[target] += (left + right) * Float(0.5).squareRoot() * volume
            }
        }
        if window.rate == rate {
            let first = Int((segment.source.seconds * Double(rate) + 0.000_01).rounded(.down)) + range.lowerBound - Self.sample(segment.span.start, rate)
            try window.load(first ..< first + range.count)
            for (index, output) in range.enumerated() { emit(output, window.samples[index * source], window.samples[index * source + source - 1]) }
            return
        }
        let filter = filters[window.rate] ?? MediaSoundFilter(step: step)
        filters[window.rate] = filter
        let first = Int(place(range.lowerBound).rounded(.down)) + 1 - filter.half
        try window.load(first ..< Int(place(range.upperBound - 1).rounded(.down)) + filter.half + 1)
        for output in range {
            let place = place(output), whole = place.rounded(.down), center = Int(whole) - first
            if source == 2 {
                let (left, right) = filter.sampleStereo(window.samples, at: center, fraction: place - whole)
                emit(output, left, right)
            } else {
                let left = filter.sample(window.samples, at: center, fraction: place - whole, channel: 0, channels: source)
                emit(output, left, left)
            }
        }
    }
}
