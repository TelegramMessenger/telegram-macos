import Foundation

typealias MediaFrameStep = (value: Int64, timescale: Int32)

struct MediaInstruction {
    let span: Range<MediaTicks>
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
    let plan: MediaPlan
    let rule: MediaPictureRule
    private let muted: Bool
    private let volumes: [Int32: Float]

    init(_ plan: MediaPlan = MediaPlan(), rule: MediaPictureRule = .plain, muted: Bool = false, volumes: [Int32: Float] = [:]) {
        (self.plan, self.rule, self.muted, self.volumes) = (plan, rule, muted, volumes)
    }

    static func resolve(_ source: PlatformMediaSource, decoder: PlatformMediaDecoding) -> PortableMediaComposition? {
        switch source {
        case let .url(url): return PortableMediaComposition(url: url, decoder: decoder)
        case let .composition(composition): return composition as? PortableMediaComposition
        }
    }

    convenience init?(url: URL, decoder: PlatformMediaDecoding) {
        guard let plan = decoder.contents(of: url).flatMap({ MediaDraft($0, of: url).planned() }) else { return nil }
        self.init(plan)
    }

    var length: MediaTicks { plan.length }
    var duration: Double { length.seconds }
    var hasAudio: Bool { !plan.sounds.isEmpty }

    var renderSize: CGSize {
        switch rule {
        case let .filter(size?, _, _, _) where size.width > 0 && size.height > 0: return size
        case let .compositor(size, _, _) where size.width > 0 && size.height > 0: return size
        case let .placed(size, _, _): return size
        default: return plan.pictures.first?.orientedSize ?? CGSize(width: 0, height: 0)
        }
    }

    func volume(of track: Int32) -> Float { volumes[track] ?? (muted ? 0 : 1) }

    func withAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) -> PlatformVideoComposition { with(muted: muted, trackVolumes) }

    func with(muted: Bool, _ volumes: [Int32: Float]) -> PortableMediaComposition {
        PortableMediaComposition(plan, rule: rule, muted: muted, volumes: volumes)
    }

    func with(_ rule: MediaPictureRule) -> PortableMediaComposition {
        PortableMediaComposition(plan, rule: rule, muted: muted, volumes: volumes)
    }
}

final class PortableMediaCompositionBuilder: PlatformVideoCompositionBuilder {
    private let decoder: PlatformMediaDecoding
    private var film = MediaDraft()
    private var rule = MediaPictureRule.plain

    init(decoder: PlatformMediaDecoding) { self.decoder = decoder }

    private func draft(_ source: PlatformMediaSource) -> (film: MediaDraft, sounds: Int)? {
        switch source {
        case let .url(url): return decoder.contents(of: url).map { (MediaDraft($0, of: url), $0.sounds.count) }
        case let .composition(composition): return (composition as? PortableMediaComposition).map { ($0.plan.draft, $0.plan.sounds.count) }
        }
    }

    private func insert(_ source: MediaDraft?, sound: Int? = nil, _ range: PlatformMediaRange?, at destination: Double, intoTrack track: Int32?, keepsTransform: Bool = false) -> Int32? {
        guard let source, let next = film.inserting(source, sound: sound, range?.span, at: MediaTicks(edit: destination), intoTrack: track, keepsTransform: keepsTransform) else { return nil }
        film = next
        return next.inserted.id
    }

    func insertVideo(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool) -> PlatformMediaTrackInfo? {
        insert(draft(source)?.film, range, at: destination, intoTrack: trackID, keepsTransform: preserveTransform).map { _ in
            let (id, clip, size, transform) = film.inserted
            return PlatformMediaTrackInfo(trackID: id, preferredTransform: transform, naturalSize: size, timeRange: PlatformMediaRange(start: clip.lowerBound.seconds, duration: clip.duration.seconds))
        }
    }

    func insertAudio(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        insert(draft(source)?.film, sound: 0, range, at: destination, intoTrack: trackID)
    }

    func insertAllAudio(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double) -> [Int32] {
        guard let (film, sounds) = draft(source) else { return [] }
        return (0 ..< sounds).compactMap { insert(film, sound: $0, range, at: destination, intoTrack: nil) }
    }

    func applyPictureFilter(renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) {
        rule = .filter(size: renderSize, step: frameDuration, renderer: renderer, render: render)
    }

    func applyCustomCompositor(renderSize: CGSize, frameDuration: (value: Int64, timescale: Int32), instructions: [(range: PlatformMediaRange, trackIDs: [Int32], render: (Double, (Int32) -> PlatformPicture?) -> PlatformPicture?)]) {
        let spans = film.planned(until: instructions.map { MediaTicks(edit: $0.range.end) })?.spans ?? []
        rule = .compositor(size: renderSize, step: frameDuration, instructions: zip(spans, instructions).compactMap { span, item in
            span.isEmpty ? nil : MediaInstruction(span: span, trackIDs: item.trackIDs, render: item.render)
        })
    }

    func build() -> PlatformVideoComposition { PortableMediaComposition(MediaPlan(film), rule: rule) }
}
