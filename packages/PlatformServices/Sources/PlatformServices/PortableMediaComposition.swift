import Foundation

typealias MediaFrameStep = (value: Int64, timescale: Int32)

struct MediaInstruction {
    let span: MediaSpan
    let trackIDs: [Int32]
    let render: (Double, (Int32) -> PlatformPicture?) -> PlatformPicture?
}

enum MediaPictureRule {
    case plain
    case filter(size: CGSize?, step: MediaFrameStep?, renderer: PlatformPictureRenderer?, render: (PlatformPicture, Double) -> PlatformPicture)
    case compositor(size: CGSize, step: MediaFrameStep, instructions: [MediaInstruction])
    case placed(size: CGSize, step: MediaFrameStep, transform: AffineTransform)
}

final class PortableMediaComposition: PlatformVideoComposition {
    let pictures: [MediaTimeline]
    let sounds: [MediaTimeline]
    let rule: MediaPictureRule
    let length: MediaTicks
    var place: MediaExportPlace?
    private let muted: Bool
    private let volumes: [Int32: Float]

    init(pictures: [MediaTimeline] = [], sounds: [MediaTimeline] = [], rule: MediaPictureRule = .plain, muted: Bool = false, volumes: [Int32: Float] = [:], length: MediaTicks = .zero) {
        (self.pictures, self.sounds, self.rule, self.muted, self.volumes) = (pictures, sounds, rule, muted, volumes)
        self.length = (pictures + sounds).reduce(length) { max($0, $1.end) }
    }

    static func resolve(_ source: PlatformMediaSource, decoder: @autoclosure () -> PlatformMediaDecoding) -> PortableMediaComposition? {
        switch source {
        case let .url(url): return PortableMediaComposition(url: url, decoder: decoder())
        case let .composition(composition): return composition as? PortableMediaComposition
        }
    }

    convenience init?(url: URL, decoder: PlatformMediaDecoding) {
        guard let contents = decoder.contents(of: url) else { return nil }
        self.init(url: url, contents: contents)
    }

    convenience init(url: URL, contents: PlatformMediaContents) {
        let picture = MediaTimeline(picture: contents, of: url, id: 1)
        let first: Int32 = picture == nil ? 1 : 2
        var sounds = contents.sounds.enumerated().map { MediaTimeline(sound: $0.offset, $0.element, of: url, id: first + Int32($0.offset)) }
        for range in contents.unreadableSounds { sounds.append(MediaTimeline(unreadable: range, of: url, id: first + Int32(sounds.count))) }
        self.init(pictures: picture.map { [$0] } ?? [], sounds: sounds, length: MediaTicks(contents.duration))
    }

    var duration: Double { length.seconds }
    var hasAudio: Bool { hasAudio(in: MediaSpan(.zero, length)) }

    func hasAudio(in range: MediaSpan) -> Bool {
        sounds.contains { volume(of: $0.id) != 0 && $0.segments.contains { $0.span.clipped(to: range).duration > .zero } }
    }

    var renderSize: CGSize {
        switch rule {
        case let .filter(size?, _, _, _) where size.width > 0 && size.height > 0: return size
        case let .compositor(size, _, _) where size.width > 0 && size.height > 0: return size
        case let .placed(size, _, _): return size
        default: return pictures.first.map { MediaOrientation($0).size } ?? CGSize(width: 0, height: 0)
        }
    }

    func volume(of track: Int32) -> Float { volumes[track] ?? (muted ? 0 : 1) }

    func withAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) -> PlatformVideoComposition { with(muted: muted, trackVolumes) }

    func with(muted: Bool, _ volumes: [Int32: Float]) -> PortableMediaComposition {
        PortableMediaComposition(pictures: pictures, sounds: sounds, rule: rule, muted: muted, volumes: volumes, length: length)
    }

    func with(_ rule: MediaPictureRule) -> PortableMediaComposition {
        PortableMediaComposition(pictures: pictures, sounds: sounds, rule: rule, muted: muted, volumes: volumes, length: length)
    }
}

final class PortableMediaCompositionBuilder: PlatformVideoCompositionBuilder {
    private static let tick = MediaTicks(edit: 1 / 600.0)
    private let decoder: PlatformMediaDecoding
    private var pictures: [MediaTimeline] = []
    private var sounds: [MediaTimeline] = []
    private var lastID: Int32 = 0
    private var cuts: [MediaTicks] = [.zero]
    private var rule = MediaPictureRule.plain

    init(decoder: PlatformMediaDecoding) { self.decoder = decoder }

    private func time(_ seconds: Double) -> MediaTicks {
        let requested = MediaTicks(edit: max(0, seconds))
        func distance(_ cut: MediaTicks) -> Int64 { abs((cut - requested).value) }
        return cuts.min { distance($0) < distance($1) }.flatMap { distance($0) <= Self.tick.value ? $0 : nil } ?? requested
    }

    private func open(_ track: Int32?, in timelines: inout [MediaTimeline]) -> Int {
        if let track, let index = timelines.firstIndex(where: { $0.id == track }) { return index }
        let isFree = track.map { track in track > 0 && !(pictures + sounds).contains { $0.id == track } } ?? false
        let id = isFree ? track ?? 0 : lastID + 1
        lastID = max(lastID, id)
        timelines.append(MediaTimeline(id: id))
        return timelines.count - 1
    }

    func insertVideo(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool) -> PlatformMediaTrackInfo? {
        guard let source = PortableMediaComposition.resolve(source, decoder: decoder)?.pictures.first else { return nil }
        let clip = range.map { source.span.clipped(to: MediaSpan($0)) } ?? source.span
        guard clip.duration > .zero else { return nil }
        var pictures = pictures
        let index = open(trackID, in: &pictures), start = time(destination)
        pictures[index].insert(clip, of: source, at: start)
        if preserveTransform { pictures[index].transform = source.transform }
        self.pictures = pictures
        cuts += [start, start + clip.duration]
        return PlatformMediaTrackInfo(trackID: pictures[index].id, preferredTransform: source.transform, naturalSize: source.size, timeRange: clip.range)
    }

    func insertAudio(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        PortableMediaComposition.resolve(source, decoder: decoder)?.sounds.first.flatMap { insert($0, range, at: time(destination), intoTrack: trackID) }
    }

    func insertAllAudio(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double) -> [Int32] {
        let start = time(destination)
        return PortableMediaComposition.resolve(source, decoder: decoder)?.sounds.compactMap { insert($0, range, at: start, intoTrack: nil) } ?? []
    }

    private func insert(_ source: MediaTimeline, _ range: PlatformMediaRange?, at start: MediaTicks, intoTrack trackID: Int32?) -> Int32? {
        let requested = range.map(MediaSpan.init(_:)) ?? source.span
        let clip = source.span.clipped(to: requested)
        guard clip.duration > .zero else { return nil }
        var sounds = sounds
        let index = open(trackID, in: &sounds)
        sounds[index].insert(clip, of: source, at: start + (clip.start - requested.start))
        self.sounds = sounds
        return sounds[index].id
    }

    func applyPictureFilter(renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) {
        rule = .filter(size: renderSize, step: frameDuration, renderer: renderer, render: render)
    }

    func applyCustomCompositor(renderSize: CGSize, frameDuration: (value: Int64, timescale: Int32), instructions: [(range: PlatformMediaRange, trackIDs: [Int32], render: (Double, (Int32) -> PlatformPicture?) -> PlatformPicture?)]) {
        var start = MediaTicks.zero
        let length = (pictures + sounds).reduce(MediaTicks.zero) { max($0, $1.end) }
        rule = .compositor(size: renderSize, step: frameDuration, instructions: instructions.enumerated().compactMap { index, item in
            let requested = time(item.range.end)
            let end = index == instructions.count - 1 ? max(length, requested) : requested
            guard end > start else { return nil }
            defer { start = end }
            return MediaInstruction(span: MediaSpan(start, end), trackIDs: item.trackIDs, render: item.render)
        })
    }


    func build() -> PlatformVideoComposition {
        PortableMediaComposition(pictures: pictures, sounds: sounds, rule: rule)
    }
}
