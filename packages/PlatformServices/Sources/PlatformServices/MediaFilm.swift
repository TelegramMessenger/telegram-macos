import Foundation

final class MediaFilm: PlatformMediaDecoding {
    private struct Edits {
        var version = 0
        var rule: MediaPictureRule?
        var isMuted = false
        var volumes: [Int32: Float]?
    }

    static let composed = URL(fileURLWithPath: "/composition")
    let url: URL
    private let decoder: PlatformMediaDecoding
    private let output: PlatformPictures
    private let opening = NSLock()
    private let changing = NSLock()
    private var opened: PortableMediaComposition?
    private var edits = Edits()

    init?(_ source: PlatformMediaSource, _ decoder: PlatformMediaDecoding, _ output: PlatformPictures) {
        switch source {
        case let .url(url): self.url = url
        case let .composition(composition):
            guard let composition = composition as? PortableMediaComposition else { return nil }
            (url, opened) = (Self.composed, composition)
        }
        (self.decoder, self.output) = (decoder, output)
    }

    func show(_ rule: MediaPictureRule) {
        changing.withLock { (edits.rule, edits.version) = (rule, edits.version + 1) }
    }

    func setVolumes(muted: Bool, _ volumes: [Int32: Float]) {
        changing.withLock { (edits.isMuted, edits.volumes) = (muted, volumes.mapValues { $0.isFinite ? max(0, $0) : 0 }) }
    }

    private func original() -> PortableMediaComposition? {
        opening.withLock {
            if let opened = changing.withLock({ self.opened }) { return opened }
            let result = PortableMediaComposition(url: url, decoder: decoder)
            changing.withLock { opened = result }
            return result
        }
    }

    private func current() -> (composition: PortableMediaComposition, version: Int)? {
        guard let original = original() else { return nil }
        let edits = changing.withLock { self.edits }
        return (Self.edited(original, edits), edits.version)
    }

    var isSilent: Bool {
        let (opened, edits) = changing.withLock { (self.opened, self.edits) }
        guard let composition = opened.map({ Self.edited($0, edits) }) else { return false }
        return composition.sounds.allSatisfy { composition.volume(of: $0.id) == 0 }
    }

    private static func edited(_ original: PortableMediaComposition, _ edits: Edits) -> PortableMediaComposition {
        var result = edits.rule.map(original.with) ?? original
        if let volumes = edits.volumes { result = result.with(muted: edits.isMuted, volumes) }
        return result
    }

    func contents(of url: URL) -> PlatformMediaContents? {
        guard url == self.url, let composition = current()?.composition, let zero = MediaTicks.zero.time, let duration = composition.length.time else { return nil }
        let picture = composition.pictures.first.flatMap { track -> PlatformMediaContents.Picture? in
            var span = track.span
            if case .compositor = composition.rule { span = MediaSpan(.zero, composition.length) }
            guard let start = span.start.time, let length = span.duration.time else { return nil }
            return PlatformMediaContents.Picture(start: start, duration: length, size: composition.renderSize, frameRate: track.frameRate)
        }
        let sound = MediaSoundMix(composition, decoder).flatMap { mix in
            composition.sounds.map(\.end).max()?.time.flatMap { PlatformMediaContents.Sound(start: zero, duration: $0, sampleRate: mix.rate, channels: mix.channels) }
        }
        let unreadable = sound == nil && composition.hasAudio ? [PlatformMediaRange(start: 0, duration: duration.seconds)] : []
        return PlatformMediaContents(duration: duration, picture: picture, sounds: sound.map { [$0] } ?? [], unreadableSounds: unreadable)
    }

    func openPictures(of url: URL) -> PlatformMediaPictureReader? {
        guard url == self.url, original()?.pictures.isEmpty == false else { return nil }
        return Pictures(self)
    }

    func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? {
        guard url == self.url, index == 0, let composition = current()?.composition, let mix = MediaSoundMix(composition, decoder) else { return nil }
        return Sound(self, mix)
    }

    private final class Pictures: PlatformMediaPictureReader {
        private let film: MediaFilm
        private var pictures: (version: Int, value: MediaPictures)?
        private var target: MediaTicks? = .zero
        private var last = MediaTicks.zero

        init(_ film: MediaFilm) { self.film = film }

        func seek(to time: PlatformVideoTime) -> Bool {
            target = max(.zero, MediaTicks(time))
            return true
        }

        func read() -> PlatformMediaRead<PlatformMediaPicture> { read(from: .zero) }
        func read(notBefore time: PlatformVideoTime) -> PlatformMediaRead<PlatformMediaPicture> { read(from: MediaTicks(time)) }

        private func read(from earliest: MediaTicks) -> PlatformMediaRead<PlatformMediaPicture> {
            do {
                let pictures = try latest()
                guard var next = try target.map(pictures.time(near:)) ?? pictures.time(after: last) else { return .ended }
                if next < earliest { next = max(next, pictures.time(near: earliest) ?? next) }
                guard let time = next.time else { return .failed }
                let frame = try pictures.shown(at: next)
                (target, last) = (nil, next)
                return .next(PlatformMediaPicture(frame: frame, time: time))
            } catch {
                return .failed
            }
        }

        private func latest() throws -> MediaPictures {
            guard let (composition, version) = film.current() else { throw MediaDecodingFailure() }
            if let pictures, pictures.version == version { return pictures.value }
            guard let value = [composition, composition.with(.plain)].lazy.compactMap({ [film, pictures] in
                MediaPictures($0, film.decoder, film.output, after: pictures?.value)
            }).first else { throw MediaDecodingFailure() }
            pictures = (version, value)
            return value
        }
    }

    private final class Sound: PlatformMediaSoundReader {
        private static let block = 2048
        private let film: MediaFilm
        private let mix: MediaSoundMix

        init(_ film: MediaFilm, _ mix: MediaSoundMix) { (self.film, self.mix) = (film, mix) }

        func seek(to time: PlatformVideoTime) -> Bool {
            mix.move(to: max(.zero, MediaTicks(time)))
            return true
        }

        func read() -> PlatformMediaRead<PlatformMediaSound> {
            guard let composition = film.current()?.composition, let time = PlatformVideoTime(ticks: Int64(mix.position), timescale: Int32(mix.rate)) else { return .failed }
            mix.composition = composition
            do {
                return try mix.read(Self.block).map { .next(PlatformMediaSound(samples: $0.map { min(max($0, -1), 1) }, time: time)) } ?? .ended
            } catch {
                return .failed
            }
        }
    }
}
