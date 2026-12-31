import Foundation

public struct PlatformMediaSampleMaker {
    public let picture: (PlatformVideoFrame, PlatformVideoTime) -> AnyObject
    public let sound: (_ samples: [Float], _ channels: Int, _ sampleRate: Int, PlatformVideoTime) -> AnyObject

    public init(picture: @escaping (PlatformVideoFrame, PlatformVideoTime) -> AnyObject,
                sound: @escaping (_ samples: [Float], _ channels: Int, _ sampleRate: Int, PlatformVideoTime) -> AnyObject) {
        (self.picture, self.sound) = (picture, sound)
    }
}

final class MediaCancellation {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

public final class PortableMediaEditing: PlatformMediaEditing {
    private static let movieScale: Int32 = 600
    private let decoder: PlatformMediaDecoding
    private let pictures: PlatformPictures
    private let samples: PlatformMediaSampleMaker
    private let openMovie: MediaMovieOpener
    private let makeSurface: (() -> PlatformVideoSurface)?

    init(decoder: PlatformMediaDecoding, pictures: PlatformPictures, samples: PlatformMediaSampleMaker, opener: @escaping MediaMovieOpener, makeSurface: (() -> PlatformVideoSurface)?) {
        (self.decoder, self.pictures, self.samples, openMovie, self.makeSurface) = (decoder, pictures, samples, opener, makeSurface)
    }

    public convenience init(decoder: PlatformMediaDecoding, pictures: PlatformPictures, samples: PlatformMediaSampleMaker, openMovie: @escaping PlatformMovieOpener,
                            makeSurface: (() -> PlatformVideoSurface)? = nil) {
        self.init(decoder: decoder, pictures: pictures, samples: samples, opener: { url, format, _ in openMovie(url, format) }, makeSurface: makeSurface)
    }

    public func makeCompositionPlayer() -> PlatformMediaPlayer? { makeSurface.map { PortableMediaPlayer(surface: $0(), decoder: decoder, pictures: pictures) } }

    public func inspect(url: URL) -> PlatformMediaInfo? { inspect(url: url, forTrimming: false) }

    public func inspect(url: URL, forTrimming: Bool) -> PlatformMediaInfo? {
        guard let contents = decoder.contents(of: url), contents.picture != nil || !contents.sounds.isEmpty else { return nil }
        let sound = forTrimming ? contents.trimSound.map { contents.sounds[$0] } : contents.sounds.first, picture = contents.picture
        var info = PlatformMediaInfo(
            duration: contents.duration.seconds, videoStart: picture?.start.seconds ?? 0, videoDuration: picture?.duration.seconds ?? 0,
            orientedSize: MediaTimeline(picture: contents, of: url, id: 1).map { MediaOrientation($0).size } ?? CGSize(width: 0, height: 0),
            hasVideo: picture != nil, hasAudio: sound != nil || !contents.unreadableSounds.isEmpty,
            audioStart: sound?.start.seconds ?? contents.unreadableSounds.first?.start ?? 0, audioDuration: sound?.duration.seconds ?? contents.unreadableSounds.first?.duration ?? 0,
            title: contents.title, locationStrings: contents.locationStrings)
        if sound == nil { info.unreadableSounds = contents.unreadableSounds }
        return info
    }

    public func trimmedVideo(url: URL, start: Double, end: Double, includeAudio: Bool) -> PlatformVideoComposition? {
        trimmedVideo(url: url, start: start, end: end, includeAudio: includeAudio, decoder: decoder)
    }

    public func trimmedVideo(url: URL, start: Double, end: Double, includeAudio: Bool, isCancelled: @escaping () -> Bool) -> PlatformVideoComposition? {
        guard !isCancelled() else { return nil }
        return trimmedVideo(url: url, start: start, end: end, includeAudio: includeAudio, decoder: decoder.exporting(to: CGSize(width: 0, height: 0), isCancelled: isCancelled))
    }

    private func trimmedVideo(url: URL, start: Double, end: Double, includeAudio: Bool, decoder: PlatformMediaDecoding) -> PlatformVideoComposition? {
        guard start.isFinite, end.isFinite, let contents = decoder.contents(of: url) else { return nil }
        let source = PortableMediaComposition(url: url, contents: contents)
        guard let video = source.pictures.first else { return nil }
        let clip = MediaSpan(MediaTicks(edit: max(0, start)), min(MediaTicks(edit: end), source.length))
        guard clip.clipped(to: video.span).duration > .zero else { return nil }
        if includeAudio, !contents.unreadableSounds.isEmpty, source.hasAudio(in: clip) { return nil }
        var picture = MediaTimeline(id: 1)
        picture.transform = video.transform
        picture.insert(clip, of: video, at: .zero)
        var sounds: [MediaTimeline] = []
        if includeAudio, let index = contents.trimSound {
            let overlap = clip.clipped(to: source.sounds[index].span)
            if overlap.duration > .zero {
                var sound = MediaTimeline(id: 2)
                sound.insert(overlap, of: source.sounds[index], at: overlap.start - clip.start)
                sounds = [sound]
            }
        }
        return PortableMediaComposition(pictures: [picture], sounds: sounds)
    }

    public func makeCompositionBuilder() -> PlatformVideoCompositionBuilder { PortableMediaCompositionBuilder(decoder: decoder) }

    public func makePictureComposition(of source: PlatformMediaSource, renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) -> PlatformVideoComposition {
        (PortableMediaComposition.resolve(source, decoder: decoder) ?? PortableMediaComposition()).with(.filter(size: renderSize, step: frameDuration, renderer: renderer, render: render))
    }

    public func makeSampleReader(for composition: PlatformVideoComposition, audioChannels: Int) -> PlatformMediaSampleReader? {
        guard let composition = PortableMediaComposition.resolve(.composition(composition), decoder: decoder), (1 ... 2).contains(audioChannels) else { return nil }
        let cancellation = MediaCancellation(), decoder = decoder.exporting(to: composition.renderSize) { cancellation.isCancelled }
        guard let pictures = MediaPictures(composition, decoder, pictures) else { return nil }
        let sound = composition.hasAudio ? MediaSoundMix(composition, decoder, channels: audioChannels) : nil
        guard !composition.hasAudio || sound != nil else { return nil }
        return PortableMediaSampleReader(pictures, sound, samples, cancellation)
    }

    public func frame(of source: PlatformMediaSource, at seconds: Double, maximumSize: CGSize, tolerance: Double) -> PlatformImage? {
        frame(of: source, at: seconds, maximumSize: maximumSize, tolerance: tolerance, for: nil) { false }
    }

    public func frame(of source: PlatformMediaSource, at seconds: Double, maximumSize: CGSize, tolerance: Double, for export: PlatformVideoComposition?, isCancelled: @escaping () -> Bool) -> PlatformImage? {
        let decoder = decoder.exporting(to: CGSize(width: 0, height: 0), isCancelled: isCancelled)
        guard seconds.isFinite, !isCancelled(), let composition = PortableMediaComposition.resolve(source, decoder: decoder),
              let pictures = MediaPictures(composition, decoder, pictures, isCancelled: isCancelled) else { return nil }
        let export = export as? PortableMediaComposition
        var place: MediaExportPlace?
        if let export {
            guard let rendered = MediaPictures(export, decoder, self.pictures) else { return nil }
            place = MediaExportPlace.wait(for: rendered, isCancelled: isCancelled)
            guard place != nil else { return nil }
        }
        let last = composition.length - MediaTicks(value: 1)
        let time = max(.zero, tolerance == .infinity ? min(last, MediaTicks(edit: seconds)) : MediaTicks(edit: seconds))
        guard let image = Self.still(pictures, at: time, maximumSize), !isCancelled() else { return nil }
        if let export { place?.keep(for: export) }
        return image
    }

    static func still(_ pictures: MediaPictures, at time: MediaTicks, _ maximum: CGSize) -> PlatformImage? {
        guard time < pictures.composition.length, let image = try? pictures.image(at: time) else { return nil }
        let limits = [(maximum.width, image.width), (maximum.height, image.height)].filter { $0.0 > 0 && $0.0.isFinite }
        guard let (limit, side) = limits.min(by: { $0.0 / CGFloat($0.1) < $1.0 / CGFloat($1.1) }), limit < CGFloat(side) else { return image }
        func fitted(_ edge: Int) -> Int { max(1, Int(CGFloat(edge) * limit / CGFloat(side))) }
        return image.resized(width: fitted(image.width), height: fitted(image.height))
    }

    public func generateThumbnails(of source: PlatformMediaSource, size: CGSize, times: [Double], reply: @escaping (_ index: Int, _ time: Double, _ image: PlatformImage?) -> Void) -> PlatformCancellable {
        let cancellation = MediaCancellation()
        guard !times.isEmpty else { return PlatformBlockObservation {} }
        let decoder = decoder.exporting(to: CGSize(width: 0, height: 0)) { cancellation.isCancelled }, output = pictures
        DispatchQueue(label: "PlatformServices.media.thumbnails", qos: .userInitiated).async {
            guard !cancellation.isCancelled, let composition = PortableMediaComposition.resolve(source, decoder: decoder) else { return }
            let pictures = MediaPictures(composition, decoder, output, isCancelled: { cancellation.isCancelled })
            for (index, seconds) in times.enumerated() {
                guard !cancellation.isCancelled else { return }
                let time = PlatformVideoTime(seconds: seconds, timescale: 1_000_000_000).map(MediaTicks.init)
                let image = time.flatMap { time in pictures.flatMap { Self.still($0, at: time, size) } }
                guard !cancellation.isCancelled else { return }
                reply(index, seconds, image)
            }
        }
        return PlatformBlockObservation { cancellation.cancel() }
    }

    public func readMonoPCM16(url: URL, sampleRate: Int, handler: (_ bytes: [UInt8], _ timestampSeconds: Double) -> Void) {
        guard let source = PortableMediaComposition(url: url, decoder: decoder), let first = source.sounds.first,
              let mix = MediaSoundMix(PortableMediaComposition(sounds: [first]), decoder, channels: 1, rate: sampleRate, range: first.span) else { return }
        var position = mix.position
        while let samples = try? mix.read() {
            handler(MediaSoundMix.bytes(samples), Double(position) / Double(sampleRate))
            position = mix.position
        }
    }

    private func refused(_ completion: (Bool) -> Void) -> PlatformCancellable {
        completion(false)
        return PlatformBlockObservation {}
    }

    private func export(to url: URL, completion: @escaping (Bool) -> Void, _ body: @escaping (MediaMovieExport) -> Bool) -> PlatformCancellable {
        let cancellation = MediaCancellation()
        guard url.isFileURL, !FileManager.default.fileExists(atPath: url.path) else { return refused(completion) }
        DispatchQueue(label: "PlatformServices.media.export", qos: .userInitiated).async { [openMovie] in
            completion(MediaMovieExport.save(to: url, open: openMovie, isCancelled: { cancellation.isCancelled }, body))
        }
        return PlatformBlockObservation { cancellation.cancel() }
    }

    private func export(_ source: PlatformMediaSource, to url: URL, range: PlatformMediaRange?, settings: MediaMovieSettings, completion: @escaping (Bool) -> Void) -> PlatformCancellable {
        let (decoder, output) = (decoder, pictures)
        return export(to: url, completion: completion) { job in
            guard let composition = PortableMediaComposition.resolve(source, decoder: decoder.exporting(to: CGSize(width: 0, height: 0), isCancelled: job.isCancelled)),
                  !job.isCancelled() else { return false }
            return job.run(composition, decoder, output, range: range.map(MediaSpan.init(_:)) ?? MediaSpan(.zero, composition.length), settings: settings)
        }
    }

    public func transcode(_ composition: PlatformVideoComposition, to url: URL, videoBitRate: Int, audio: PlatformAACEncoderConfiguration, completion: @escaping (Bool) -> Void) -> PlatformCancellable {
        guard let composition = composition as? PortableMediaComposition, videoBitRate > 0, audio.outputSampleRate > 0, audio.bitRate > 0 else { return refused(completion) }
        let settings = MediaMovieSettings(videoBitRate: videoBitRate, sound: (audio.outputSampleRate, audio.outputChannels, audio.bitRate))
        return export(.composition(composition), to: url, range: nil, settings: settings, completion: completion)
    }

    public func passthroughSize(_ display: CGSize) -> CGSize {
        guard let width = Int(exactly: display.width.rounded()), let height = Int(exactly: display.height.rounded()),
              PlatformVideoFrame.bytes(width: width, height: height) > 0 else { return display }
        let size = PlatformH264EncoderConfiguration.size(nearest: width, height)
        return CGSize(width: CGFloat(size.width), height: CGFloat(size.height))
    }

    public func passthrough(_ composition: PlatformVideoComposition, to url: URL, completion: @escaping (URL?) -> Void) -> PlatformCancellable {
        export(.composition(composition), to: url, range: nil, settings: MediaMovieSettings()) { completion($0 ? url : nil) }
    }

    public func export(_ source: PlatformMediaSource, to url: URL, fileType: PlatformMediaExportFileType, timeRange: PlatformMediaRange?, optimizeForNetwork: Bool, completion: @escaping (Bool) -> Void) -> PlatformCancellable {
        export(source, to: url, range: timeRange, settings: MediaMovieSettings(), completion: completion)
    }

    public func writeStillVideo(image: PlatformImage, size: CGSize, duration: Double, fps: Int32, to url: URL, completion: @escaping (Bool) -> Void) -> PlatformCancellable {
        let width = Int(exactly: size.width.rounded()) ?? 0, height = Int(exactly: size.height.rounded()) ?? 0
        guard duration.isFinite, duration > 0, duration <= 3600, fps > 0, let frame = image.resized(width: width, height: height).flatMap({ PlatformVideoFrame($0) }) else { return refused(completion) }
        return export(to: url, completion: completion) { job in
            job.run(size: (width, height), count: max(1, Int((duration * Double(fps)).rounded(.up))), bitRate: nil,
                    frame: { index in PlatformVideoTime(ticks: Int64(index), timescale: fps).map { (frame, $0) } },
                    end: { PlatformVideoTime(seconds: duration, timescale: MediaTicks.scale) })
        }
    }

    public func writeMovie(frames count: Int, size: CGSize, to url: URL, isCancelled: @escaping () -> Bool, frame: (Int) -> PlatformMovieFrame?) -> PlatformMovieResult {
        guard (1 ... 4096).contains(count), let width = Int(exactly: size.width), let height = Int(exactly: size.height),
              PlatformVideoFrame.bytes(width: width, height: height) > 0 else { return .failed }
        guard !isCancelled() else { return .cancelled }
        guard url.isFileURL else { return .failed }
        if PlatformFiles.exists(url), !PlatformFiles.remove(url) { return .failed }
        var total = 0.0
        func nextFrame(_ index: Int) -> (frame: PlatformVideoFrame, time: PlatformVideoTime)? {
            guard let next = frame(index), next.image.width == width, next.image.height == height, (0 ... 655.35).contains(next.seconds),
                  let picture = PlatformVideoFrame(next.image) else { return nil }
            let seconds = next.seconds < 0.011 ? 0.1 : next.seconds
            guard total + seconds <= 3600 else { return nil }
            defer { total += seconds }
            return PlatformVideoTime(seconds: total, timescale: Self.movieScale).map { (picture, $0) }
        }
        let written = MediaMovieExport.save(to: url, open: openMovie, isCancelled: isCancelled) {
            $0.run(size: (width, height), count: count, bitRate: 512_000, frame: nextFrame, end: { PlatformVideoTime(seconds: total, timescale: Self.movieScale) })
        }
        return written ? .finished : isCancelled() ? .cancelled : .failed
    }
}

private extension PlatformMediaContents {
    var trimSound: Int? { sounds.firstIndex(where: \.isAAC) ?? sounds.indices.first }
}

final class PortableMediaSampleReader: PlatformMediaSampleReader {
    private enum State { case idle, reading, failed, cancelled }

    private var pictures: MediaPictures?
    private var sound: MediaSoundMix?
    private let samples: PlatformMediaSampleMaker
    private let cancellation: MediaCancellation
    private let state = NSLock(), pictureLock = NSLock(), soundLock = NSLock()
    private var current = State.idle
    private var time: MediaTicks?
    private var isFinished = false
    private var place: MediaExportPlace?
    let frameRate: Double
    let hasAudio: Bool

    init(_ pictures: MediaPictures, _ sound: MediaSoundMix?, _ samples: PlatformMediaSampleMaker, _ cancellation: MediaCancellation) {
        (self.pictures, self.sound, self.samples, self.cancellation) = (pictures, sound, samples, cancellation)
        frameRate = pictures.composition.pictures.first?.frameRate ?? 0
        hasAudio = sound != nil
    }

    var failed: Bool { state.withLock { current == .failed || current == .cancelled } }

    func start() -> Bool {
        let source = state.withLock { () -> MediaPictures? in
            guard current == .idle else { return nil }
            current = .reading
            return pictures
        }
        guard let source else { return false }
        guard let place = MediaExportPlace.wait(for: source, isCancelled: { self.cancellation.isCancelled }) else {
            stop(.failed)
            return false
        }
        return state.withLock {
            guard current == .reading else { return false }
            self.place = place
            return true
        }
    }

    func cancel() { stop(.cancelled) }

    private func stop(_ reason: State) {
        cancellation.cancel()
        let released = state.withLock {
            let held = (pictures, sound, place)
            (current, pictures, sound, place) = (reason, nil, nil, nil)
            return held
        }
        withExtendedLifetime(released) {}
    }

    func nextSample(_ track: PlatformMediaTrack) -> AnyObject? {
        do {
            let sample: AnyObject?
            switch track {
            case .video: sample = try pictureLock.withLock(nextPicture)
            case .audio: sample = try soundLock.withLock(nextSound)
            }
            return cancellation.isCancelled ? nil : sample
        } catch {
            stop(.failed)
            return nil
        }
    }

    private func nextPicture() throws -> AnyObject? {
        guard let pictures = state.withLock({ place == nil ? nil : pictures }) else { return nil }
        guard !isFinished, let next = try pictures.time(after: time), let stamp = next.time else {
            isFinished = true
            return nil
        }
        time = next
        return samples.picture(try pictures.frame(at: next), stamp)
    }

    private func nextSound() throws -> AnyObject? {
        guard let sound = state.withLock({ place == nil ? nil : sound }) else { return nil }
        let start = Int64(sound.position)
        guard let values = try sound.read(), let time = PlatformVideoTime(ticks: start, timescale: Int32(sound.rate)) else { return nil }
        return samples.sound(values, sound.channels, sound.rate, time)
    }
}
