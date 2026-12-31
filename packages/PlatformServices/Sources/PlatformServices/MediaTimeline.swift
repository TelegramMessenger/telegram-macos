import Foundation

struct MediaDecodingFailure: Error {}

struct MediaTicks: Comparable {
    static let scale: Int32 = 705_600_000
    static let zero = MediaTicks(value: 0)
    private static let editScale: Int64 = 600
    private static let longest = 1e8

    let value: Int64

    init(value: Int64) { self.value = value }

    init(seconds: Double) {
        value = Int64((min(Self.longest, max(0, seconds)) * Double(Self.scale)).rounded())
    }

    init(_ time: PlatformVideoTime) {
        let limit = Int64(Self.longest) * Int64(Self.scale)
        value = min(time.ticks(in: Self.scale) ?? limit, limit)
    }

    init(edit seconds: Double) {
        let bounded = seconds.isNaN ? 0 : min(max(seconds, -Self.longest), Self.longest)
        let scaled = bounded * Double(Self.editScale)
        let ticks = abs(scaled.rounded() - scaled) <= scaled.ulp ? scaled.rounded() : scaled.rounded(.towardZero)
        value = Int64(ticks) * (Int64(Self.scale) / Self.editScale)
    }

    init(index: Int64, of duration: (value: Int64, timescale: Int32)) {
        let scale = Int64(duration.timescale), total = index * duration.value
        value = total / scale * Int64(Self.scale) + (total % scale * Int64(Self.scale) + scale / 2) / scale
    }

    var seconds: Double { Double(value) / Double(Self.scale) }
    var time: PlatformVideoTime? { PlatformVideoTime(ticks: value, timescale: Self.scale) }

    static func < (a: Self, b: Self) -> Bool { a.value < b.value }
    static func + (a: Self, b: Self) -> Self { Self(value: a.value + b.value) }
    static func - (a: Self, b: Self) -> Self { Self(value: a.value - b.value) }
}

struct MediaSpan: Equatable {
    var start: MediaTicks
    var end: MediaTicks
    var duration: MediaTicks { end - start }
    var range: PlatformMediaRange { PlatformMediaRange(start: start.seconds, duration: duration.seconds) }

    init(_ start: MediaTicks, _ end: MediaTicks) { (self.start, self.end) = (start, max(start, end)) }

    init(_ range: PlatformMediaRange) {
        let start = MediaTicks(edit: range.start)
        self.init(start, start + MediaTicks(edit: range.duration))
    }

    init(track: PlatformMediaRange) {
        self.init(MediaTicks(seconds: track.start), MediaTicks(seconds: track.end))
    }

    func contains(_ time: MediaTicks) -> Bool { start <= time && time < end }
    func clipped(to other: Self) -> Self { Self(max(start, other.start), min(end, other.end)) }
    func moved(by offset: MediaTicks) -> Self { Self(start + offset, end + offset) }
}

struct MediaSegment {
    enum Kind {
        case picture(PlatformMediaContents.Picture)
        case sound(index: Int, rate: Int, channels: Int)
        case unreadableSound
    }

    let url: URL
    let kind: Kind
    var source: MediaTicks
    var span: MediaSpan

    var picture: PlatformMediaContents.Picture? {
        guard case let .picture(value) = kind else { return nil }
        return value
    }

    var size: CGSize { picture?.size ?? CGSize(width: 0, height: 0) }

    func clipped(to range: MediaSpan) -> Self? {
        let part = span.clipped(to: range)
        guard part.duration > .zero else { return nil }
        var result = self
        (result.source, result.span) = (source + (part.start - span.start), part)
        return result
    }

    func moved(by offset: MediaTicks) -> Self {
        var result = self
        result.span = span.moved(by: offset)
        return result
    }

    func hasSamePictures(as other: Self) -> Bool { (url, source, span) == (other.url, other.source, other.span) }

    func position(at time: MediaTicks) -> MediaTicks { source + (time - span.start) }
}

struct MediaTimeline {
    var id: Int32
    var transform = AffineTransform()
    private(set) var segments: [MediaSegment] = []
    private(set) var span = MediaSpan(.zero, .zero)

    init(id: Int32) { self.id = id }

    init?(picture contents: PlatformMediaContents, of url: URL, id: Int32) {
        guard let picture = contents.picture else { return nil }
        self.init(id: id)
        transform = picture.transform
        fill(url, .picture(picture), picture.start, picture.duration)
    }

    init(sound index: Int, _ sound: PlatformMediaContents.Sound, of url: URL, id: Int32) {
        self.init(id: id)
        fill(url, .sound(index: index, rate: sound.sampleRate, channels: sound.channels), sound.start, sound.duration)
    }

    init(unreadable range: PlatformMediaRange, of url: URL, id: Int32) {
        self.init(id: id)
        span = MediaSpan(track: range)
        segments = [MediaSegment(url: url, kind: .unreadableSound, source: span.start, span: span)]
    }

    private mutating func fill(_ url: URL, _ kind: MediaSegment.Kind, _ start: PlatformVideoTime, _ duration: PlatformVideoTime) {
        let start = MediaTicks(start)
        span = MediaSpan(start, start + MediaTicks(duration))
        segments = [MediaSegment(url: url, kind: kind, source: start, span: span)]
    }

    var end: MediaTicks { span.end }

    var size: CGSize { segments.first?.size ?? CGSize(width: 0, height: 0) }

    var frameRate: Double {
        var length = 0.0, frames = 0.0
        for segment in segments {
            guard let picture = segment.picture else { continue }
            length += segment.span.duration.seconds
            frames += picture.frameRate * segment.span.duration.seconds
        }
        return length > 0 ? frames / length : 0
    }

    func index(at time: MediaTicks) -> Int? { segments.firstIndex { $0.span.contains(time) } }

    mutating func insert(_ clip: MediaSpan, of source: MediaTimeline, at start: MediaTicks) {
        let length = clip.duration
        let added = source.segments.compactMap { $0.clipped(to: clip)?.moved(by: start - clip.start) }
        let before = segments.compactMap { $0.clipped(to: MediaSpan(.zero, start)) }
        let after = segments.compactMap { $0.clipped(to: MediaSpan(start, max(start, end)))?.moved(by: length) }
        segments = before + added + after
        span = MediaSpan(.zero, max(end, start) + length)
    }
}
