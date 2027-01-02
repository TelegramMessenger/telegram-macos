import Foundation
import TelegramRust

struct MediaDecodingFailure: Error {}

struct MediaTicks: Comparable {
    static let scale: Int32 = 705_600_000
    static let zero = MediaTicks(value: 0)
    private static let editScale: Int64 = 600
    private static let longest = 1e8

    let value: Int64

    init(value: Int64) { self.value = value }

    init(_ time: PlatformVideoTime) {
        let limit = Int64(Self.longest) * Int64(Self.scale)
        value = min(time.ticks(in: Self.scale) ?? limit, limit)
    }

    init(edit seconds: Double) {
        let bounded = seconds.isNaN ? 0 : min(max(seconds, -Self.longest), Self.longest)
        value = Int64((bounded * Double(Self.editScale)).rounded(.towardZero)) * (Int64(Self.scale) / Self.editScale)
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

extension Range where Bound == MediaTicks {
    var duration: MediaTicks { upperBound - lowerBound }
}

extension PlatformMediaRange {
    var span: Range<MediaTicks> {
        let start = MediaTicks(edit: start)
        return start ..< max(start, start + MediaTicks(edit: duration))
    }
}

struct MediaSegment {
    let url: URL
    let source: MediaTicks
    let span: Range<MediaTicks>
    let size: CGSize
    var upright: AffineTransform
}

struct MediaTrack {
    let id: Int32
    let span: Range<MediaTicks>
    let step: Int64
    let frameRate: Double
    let size: CGSize
    let orientedSize: CGSize
    let transform: AffineTransform
    let segments: [MediaSegment]
}

struct MediaSound {
    let id: Int32
    let span: Range<MediaTicks>
    let parts: [(url: URL, stream: Int, channels: Int)]
}

private extension [UInt8] {
    mutating func append(words: Int64...) { for word in words { append(littleEndian: word) } }
    mutating func append(_ time: PlatformVideoTime) { append(words: time.ticks, Int64(time.timescale)) }

    mutating func append(film: [UInt8]) {
        append(words: Int64(film.count / 8))
        self += film
    }
}

private extension TelegramRustReader {
    mutating func int() -> Int { Int(word(Int64.self) ?? 0) }
    mutating func number() -> CGFloat { CGFloat(f64() ?? 0) }
    mutating func ticks() -> MediaTicks { MediaTicks(value: Int64(int())) }
    mutating func span() -> Range<MediaTicks> { ticks() ..< ticks() }
    mutating func size() -> CGSize { CGSize(width: number(), height: number()) }
    mutating func transform() -> AffineTransform { AffineTransform(m11: number(), m12: number(), m21: number(), m22: number(), tX: number(), tY: number()) }

    mutating func list<Item>(_ item: (inout Self) -> Item) -> [Item] {
        (0 ..< int()).map { _ in item(&self) }
    }
}

struct MediaDraft {
    private(set) var film: [UInt8] = []
    private(set) var urls: [URL] = []

    init() {}

    init(_ contents: PlatformMediaContents, of url: URL) {
        film.reserveCapacity(256)
        film.append(words: 0)
        film.append(contents.duration)
        film.append(words: contents.picture == nil ? 0 : 1)
        if let picture = contents.picture {
            let size = picture.size, turn = picture.transform
            film.append(picture.start)
            film.append(picture.duration)
            for number in [size.width, size.height, CGFloat(picture.frameRate), turn.m11, turn.m12, turn.m21, turn.m22, turn.tX, turn.tY] {
                film.append(words: Int64(bitPattern: Double(number).bitPattern))
            }
        }
        film.append(words: Int64(contents.sounds.count))
        for sound in contents.sounds {
            film.append(sound.start)
            film.append(sound.duration)
            film.append(words: Int64(sound.sampleRate), Int64(sound.channels))
        }
        urls = [url]
    }

    private init?(_ input: [UInt8], _ urls: [URL]) {
        guard let film = telegram_film_plan(0, input, input.count).bytes else { return nil }
        var reader = TelegramRustReader(film)
        reader.offset = 136
        (self.film, self.urls) = (film, reader.list { urls[$0.int()] })
    }

    func inserting(_ source: MediaDraft, sound: Int? = nil, _ range: Range<MediaTicks>? = nil, keepsGaps: Bool = false,
                   at time: MediaTicks = .zero, intoTrack track: Int32? = nil, keepsTransform: Bool = false) -> MediaDraft? {
        var input: [UInt8] = []
        input.reserveCapacity(film.count + source.film.count + 80)
        input.append(film: film)
        input.append(words: 1)
        input.append(film: source.film)
        input.append(words: Int64(sound ?? -1), range == nil ? 0 : keepsGaps ? 2 : 1, range?.lowerBound.value ?? 0, range?.upperBound.value ?? 0,
                     time.value, Int64(track ?? 0), keepsTransform ? 1 : 0)
        return MediaDraft(input, urls + source.urls)
    }

    func planned(until ends: [MediaTicks] = []) -> MediaPlan? {
        var input: [UInt8] = []
        input.append(film: film)
        input.append(words: 0)
        for end in ends { input.append(words: end.value) }
        return MediaDraft(input, urls).map(MediaPlan.init)
    }

    var inserted: (id: Int32, span: Range<MediaTicks>, size: CGSize, transform: AffineTransform) {
        var reader = TelegramRustReader(film)
        reader.offset = 8
        return (Int32(reader.int()), reader.span(), reader.size(), reader.transform())
    }
}

struct MediaPlan {
    private(set) var draft = MediaDraft()
    private(set) var length = MediaTicks.zero, soundEnd = MediaTicks.zero
    private(set) var soundRate = 0, soundChannels = 0
    private(set) var pictures: [MediaTrack] = []
    private(set) var sounds: [MediaSound] = []
    private(set) var spans: [Range<MediaTicks>] = []

    init() {}

    init(_ draft: MediaDraft) {
        guard !draft.film.isEmpty else { return }
        let urls = draft.urls
        var reader = TelegramRustReader(draft.film)
        reader.offset = 96
        (length, soundEnd, soundRate, soundChannels) = (reader.ticks(), reader.ticks(), reader.int(), reader.int())
        reader.offset += 8
        for _ in 0 ..< 2 { _ = reader.list { $0.int() } }
        pictures = reader.list { reader in
            let id = Int32(reader.int()), span = reader.span(), step = Int64(reader.int()), rate = Double(reader.number()), size = reader.size(), oriented = reader.size()
            let transform = reader.transform(), upright = reader.transform()
            return MediaTrack(id: id, span: span, step: step, frameRate: rate, size: size, orientedSize: oriented, transform: transform, segments: reader.list { reader in
                var segment = MediaSegment(url: urls[reader.int()], source: reader.ticks(), span: reader.span(), size: reader.size(), upright: upright)
                reader.offset += 8
                (segment.upright.tX, segment.upright.tY) = (reader.number(), reader.number())
                return segment
            })
        }
        sounds = reader.list { reader in
            MediaSound(id: Int32(reader.int()), span: reader.span(), parts: reader.list { reader in
                defer { reader.offset += 32 }
                return (urls[reader.int()], reader.int(), reader.int())
            })
        }
        while reader.offset < draft.film.count { spans.append(reader.span()) }
        self.draft = draft
    }
}
