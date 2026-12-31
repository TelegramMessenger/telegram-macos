import Foundation
import TelegramRust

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

    func load(_ range: Range<Int>, required: Range<Int>) throws {
        if !isOpen || range.lowerBound < first || range.lowerBound > first + samples.count / channels + rate {
            let start = Double(max(0, range.lowerBound)) / Double(rate)
            guard let time = PlatformVideoTime(seconds: start, timescale: MediaTicks.scale), reader.seek(to: time),
                  !required.isEmpty else { throw MediaDecodingFailure() }
            (first, samples, later, isOpen, hasEnded) = (range.lowerBound, [], nil, false, false)
            for _ in 0 ..< 1024 {
                guard let part = try next(), part.start < required.upperBound else { throw MediaDecodingFailure() }
                later = part
                if part.start + part.samples.count / channels > required.lowerBound {
                    isOpen = true
                    break
                }
                try read(before: required.lowerBound)
            }
            guard isOpen else { throw MediaDecodingFailure() }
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
            guard !sound.samples.isEmpty, sound.samples.count.isMultiple(of: channels) else { throw MediaDecodingFailure() }
            return (Int((MediaTicks(sound.time).seconds * Double(rate)).rounded()), sound.samples)
        }
    }
}

final class MediaSoundMix {
    static let block = 8192
    let rate: Int
    let channels: Int
    let count: Int
    var composition: PortableMediaComposition
    private let decoder: PlatformMediaDecoding
    private let buffer: UInt64
    private var windows: [Int32: (index: Int, value: MediaSoundWindow)] = [:]
    private var tracks: [Int32: (rate: Int, channels: Int, id: UInt64, half: Int)] = [:]
    private(set) var position: Int

    init?(_ composition: PortableMediaComposition, _ decoder: PlatformMediaDecoding, channels: Int? = nil, rate: Int? = nil, range: MediaSpan? = nil) {
        var formats: [(rate: Int, channels: Int)] = []
        for track in composition.sounds {
            for segment in track.segments {
                if case let .sound(_, rate, channels) = segment.kind { formats.append((rate, channels)) }
                else if composition.volume(of: track.id) != 0, (range?.clipped(to: segment.span) ?? segment.span).duration > .zero { return nil }
            }
        }
        var empty: UInt8 = 0
        guard let channels = channels ?? formats.map(\.channels).max(), (1 ... 2).contains(channels),
              let rate = rate ?? formats.map(\.rate).max(), rate > 0,
              let buffer = telegram_media_mix_buffer_open(0, &empty, 0).object else { return nil }
        (self.composition, self.decoder, self.channels, self.rate, self.buffer) = (composition, decoder, channels, rate, buffer)
        let end = composition.sounds.map(\.end).max() ?? .zero
        count = Int(((range.map { min($0.end, end) } ?? end).seconds * Double(rate) - 0.000_01).rounded(.up))
        position = range.map { Self.sample($0.start, rate) } ?? 0
    }

    deinit {
        for track in tracks.values { _ = loom_bridge_free(track.id) }
        _ = loom_bridge_free(buffer)
    }

    static func sample(_ time: MediaTicks, _ rate: Int) -> Int { Int((time.seconds * Double(rate) + 0.000_01).rounded()) }

    func move(to time: MediaTicks) { position = Self.sample(time, rate) }

    func read(_ maximum: Int = MediaSoundMix.block) throws -> [Float]? {
        let end = min(count, position + maximum)
        guard end > position else { return nil }
        let total = (end - position) * channels
        var totalWords = UInt64(total)
        var ok: UInt8 = 0
        guard telegram_media_mix_reset(buffer, &totalWords, 8, &ok, 1) == TELEGRAM_RUST_DONE else { throw MediaDecodingFailure() }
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
                try add(track.id, window, part, volume)
            }
        }
        var mixed = [Float](repeating: 0, count: total)
        var empty: UInt8 = 0
        guard telegram_media_mix_take(buffer, &empty, 0, &mixed, total * 4) == TELEGRAM_RUST_DONE else { throw MediaDecodingFailure() }
        position = end
        return mixed
    }

    private func track(for id: Int32, rate sourceRate: Int, channels sourceChannels: Int) throws -> (id: UInt64, half: Int) {
        if let kept = tracks[id], kept.rate == sourceRate, kept.channels == sourceChannels {
            return (kept.id, kept.half)
        }
        if let old = tracks.removeValue(forKey: id) { _ = loom_bridge_free(old.id) }
        guard let inRate = UInt32(exactly: sourceRate), let outRate = UInt32(exactly: rate),
              let src = UInt32(exactly: sourceChannels), let dst = UInt32(exactly: channels) else { throw MediaDecodingFailure() }
        var args = SIMD4<UInt32>(inRate, outRate, src, dst)
        let answer = telegram_media_mix_track_open(0, &args, 16)
        guard let handle = answer.object else { throw MediaDecodingFailure() }
        tracks[id] = (sourceRate, sourceChannels, handle, answer.length)
        return (handle, answer.length)
    }

    private func add(_ trackID: Int32, _ window: MediaSoundWindow, _ range: Range<Int>, _ volume: Float) throws {
        let (handle, half) = try track(for: trackID, rate: window.rate, channels: window.channels)
        let segment = window.segment
        let step = Double(window.rate) / Double(rate)
        let shift = (segment.source - segment.span.start).seconds * Double(window.rate)
        let stop = min(count, Self.sample(segment.span.end, rate))
        let lowSample = Int((Double(range.lowerBound) * step + shift + 0.000_01).rounded(.down))
        let endSample = Int((Double(stop) * step + shift - 0.000_01).rounded(.up))
        let required = lowSample ..< max(lowSample, endSample)
        let first: Int
        let start: Int
        let offset: Double
        if half == 0 {
            let loadFirst = Int((segment.source.seconds * Double(rate) + 0.000_01).rounded(.down)) + range.lowerBound - Self.sample(segment.span.start, rate)
            try window.load(loadFirst ..< loadFirst + range.count, required: required)
            (first, start, offset) = (0, 0, 0)
        } else {
            let low = Int(max(0, Double(range.lowerBound) * step + shift).rounded(.down)) + 1 - half
            let high = Int(max(0, Double(range.upperBound - 1) * step + shift).rounded(.down)) + half + 1
            try window.load(low ..< high, required: required)
            (first, start, offset) = (low, range.lowerBound, shift)
        }
        var args = SIMD8<UInt64>(
            handle,
            UInt64((range.lowerBound - position) * channels),
            UInt64(range.count * channels),
            UInt64(bitPattern: Int64(first)),
            UInt64(start),
            offset.bitPattern,
            UInt64(volume.bitPattern),
            0
        )
        var ok: UInt8 = 0
        guard telegram_media_mix_prepare(buffer, &args, 56, &ok, 1) == TELEGRAM_RUST_DONE else { throw MediaDecodingFailure() }
        if window.samples.isEmpty {
            var zero: Float = 0
            guard telegram_media_mix_add(buffer, &zero, 0, &ok, 1) == TELEGRAM_RUST_DONE else { throw MediaDecodingFailure() }
        } else {
            guard telegram_media_mix_add(buffer, window.samples, window.samples.count * 4, &ok, 1) == TELEGRAM_RUST_DONE else { throw MediaDecodingFailure() }
        }
    }
}
