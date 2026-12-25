import PlatformServices
import Foundation
import SwiftSignalKit

package struct StoryVideoComposition {
    package let composition: PlatformVideoComposition
    let originalAudio: [Int32]
    var audioLevels: [Int32: Float] = [:]
    package var soundtrackLevels: [Int32: Float] = [:]

    package var duration: Double { composition.duration }
    var renderSize: CGSize { composition.renderSize }
    package var hasAudio: Bool { composition.hasAudio }

    package func trackVolumes(muted: Bool) -> [Int32: Float] {
        guard muted || !audioLevels.isEmpty || !soundtrackLevels.isEmpty else { return [:] }
        var volumes: [Int32: Float] = [:]
        for trackID in originalAudio {
            volumes[trackID] = muted ? 0 : (audioLevels[trackID] ?? 1)
        }
        for (trackID, volume) in soundtrackLevels {
            volumes[trackID] = volume
        }
        return volumes
    }

    func applyingAudioVolumes(muted: Bool) -> PlatformVideoComposition {
        let volumes = trackVolumes(muted: muted)
        guard !volumes.isEmpty else { return composition }
        return composition.withAudioVolumes(muted: false, trackVolumes: volumes)
    }
}

package struct StoryCollageTile {
    private final class PosterCache {
        let lock = NSLock()
        var frame: (time: Double, image: PlatformImage)?
    }

    private let cache = PosterCache()
    package let file: StoryDraftFile
    package let poster: PlatformImage
    package let videoDuration: Double?
    package let videoStart: Double
    package var trim: ClosedRange<Double>?
    package var framing = StoryCollageFraming()
    package var volume: Float = 1
    package let hasAudio: Bool

    package var displaySize: CGSize { CGSize(width: poster.width, height: poster.height) }

    package var playbackVolume: Float {
        return volume.isFinite ? min(1.5, max(0, volume)) : 1
    }

    init(file: StoryDraftFile, poster: PlatformImage, video: PlatformMediaInfo? = nil) {
        (self.file, self.poster) = (file, poster)
        (videoDuration, videoStart, hasAudio) = (video?.videoDuration, video?.videoStart ?? 0, video?.hasAudio == true)
    }

    package init?(file: StoryDraftFile) {
        if let photo = StoryCreationRendering.readPhoto(file.url, maximumPixelSize: 1280) {
            self.init(file: file, poster: photo)
        } else {
            guard let info = Platform.current.mediaEditing?.inspect(url: file.url),
                  info.hasVideo, info.videoDuration.isFinite, info.videoDuration > 0,
                  let frame = StoryCreationRendering.videoPreview(.url(file.url), at: info.videoStart) else { return nil }
            self.init(file: file, poster: frame, video: info)
        }
    }

    func finalPoster(at time: Double) -> PlatformImage {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if let frame = cache.frame, frame.time == time {
            return frame.image
        }
        let image = StoryCreationRendering.videoPreview(.url(file.url), at: time) ?? poster
        cache.frame = (time, image)
        return image
    }

    package var range: ClosedRange<Double>? {
        guard let videoDuration else { return nil }
        return StoryCreationRendering.videoRange(duration: videoDuration, start: trim?.lowerBound, end: trim?.upperBound)
    }
}

private struct StoryCollageVideoCell {
    let frame: CGRect
    let trackId: Int32?
    let transform: AffineTransform
    let poster: PlatformPicture
    let framing: StoryCollageFraming

    var frozen: Self {
        return .init(frame: frame, trackId: nil, transform: .identity, poster: poster, framing: framing)
    }
}

package struct StoryVideoCollage {
    package let grid: StoryPhotoCollage
    package let tiles: [StoryCollageTile]

    package init(grid: StoryPhotoCollage, tiles: [StoryCollageTile]) { (self.grid, self.tiles) = (grid, tiles) }

    package static let size = CGSize(width: 1080, height: 1920)

    package var duration: Double {
        return tiles.compactMap { tile in tile.range.map { $0.upperBound - $0.lowerBound } }.max() ?? 0
    }

    private static func quantized(_ seconds: Double) -> Double {
        (seconds * 600).rounded() / 600
    }

    package func compose(range: ClosedRange<Double>? = nil, adjustments: StoryCreationDrafts.Adjustments = .init(),
                 canvas: (any StoryCanvasEdits)? = nil, note: StoryCreationVideoNote? = nil, soundtrack: StoryCreationAudioTrack? = nil) -> StoryVideoComposition? {
        let range = range ?? 0...duration
        guard let media = Platform.current.mediaEditing,
              tiles.count == grid.count, range.lowerBound >= 0, range.upperBound <= duration + 0.001,
              range.upperBound > range.lowerBound,
              let processor = StoryCreationRendering.videoFrameProcessor(size: Self.size, adjustments: adjustments, canvas: canvas) else { return nil }
        let size = Self.size
        let builder = media.makeCompositionBuilder()
        var originalAudio: [Int32] = []
        var audioLevels: [Int32: Float] = [:]
        var inputs: [(cell: StoryCollageVideoCell, duration: Double)] = []
        for (tile, frame) in zip(tiles, grid.frames(in: CGRect(origin: .zero, size: size))) {
            let rect = CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height)
            guard let tileRange = tile.range else {
                inputs.append((StoryCollageVideoCell(frame: rect, trackId: nil, transform: .identity, poster: storyPicture(tile.poster), framing: tile.framing), 0))
                continue
            }
            guard let info = media.inspect(url: tile.file.url), info.hasVideo else { return nil }
            let tileStart = info.videoStart + tileRange.lowerBound
            let tileEnd = min(info.videoEnd, info.videoStart + tileRange.upperBound)
            let lastFrameTime = max(tileStart, tileEnd - 1.0 / 30.0)
            let poster = storyPicture(tile.finalPoster(at: lastFrameTime))
            let start = tileStart + range.lowerBound
            let end = min(tileEnd, tileStart + range.upperBound)
            guard end > start else {
                inputs.append((StoryCollageVideoCell(frame: rect, trackId: nil, transform: .identity, poster: poster, framing: tile.framing), 0))
                continue
            }
            let clip = PlatformMediaRange(start: start, end: end)
            guard let inserted = builder.insertVideo(from: tile.file.url, range: clip, at: 0, intoTrack: nil) else { return nil }
            let tracks = builder.insertAllAudio(from: tile.file.url, range: clip, at: 0)
            originalAudio += tracks
            if tile.playbackVolume != 1 {
                for trackID in tracks {
                    audioLevels[trackID] = tile.playbackVolume
                }
            }
            inputs.append((StoryCollageVideoCell(frame: rect, trackId: inserted.trackID, transform: inserted.preferredTransform,
                poster: poster, framing: tile.framing), Self.quantized(inserted.timeRange.duration)))
        }
        var noteSegment: (trackId: Int32, transform: AffineTransform, placement: StoryCreationVideoNote.Placement, start: Double, end: Double)?
        if let note, let overlap = note.timing.overlap(from: range.lowerBound, to: range.upperBound),
           let noteTime = note.timing.noteTime(at: overlap.start) {
            guard let info = media.inspect(url: note.file.url), info.hasVideo else { return nil }
            let clipStart = info.videoStart + noteTime
            let clipEnd = min(info.videoEnd, clipStart + (overlap.end - overlap.start))
            let position = Self.quantized(overlap.start - range.lowerBound)
            if clipEnd > clipStart {
                let clip = PlatformMediaRange(start: clipStart, end: clipEnd)
                guard let inserted = builder.insertVideo(from: note.file.url, range: clip, at: position, intoTrack: nil) else { return nil }
                _ = builder.insertAllAudio(from: note.file.url, range: clip, at: position)
                noteSegment = (inserted.trackID, inserted.preferredTransform, note.timing.placement ?? .init(),
                    position, Self.quantized(position + inserted.timeRange.duration))
            }
        }
        var boundaries = Set(inputs.map(\.duration) + [0])
        if let noteSegment {
            boundaries.insert(noteSegment.start)
            boundaries.insert(noteSegment.end)
        }
        let sorted = boundaries.sorted()
        guard sorted.count > 1 else { return nil }
        let instructions: [(range: PlatformMediaRange, trackIDs: [Int32], render: (Double, (Int32) -> PlatformPicture?) -> PlatformPicture?)] = zip(sorted, sorted.dropFirst()).map { start, end in
            let cells = inputs.map { cell, duration in
                if start >= duration {
                    return cell.frozen
                }
                return cell
            }
            let note = noteSegment.flatMap { segment in
                start >= segment.start && start < segment.end ? (trackId: segment.trackId, transform: segment.transform, placement: segment.placement) : nil
            }
            let trackIDs = cells.compactMap(\.trackId) + (note.map { [$0.trackId] } ?? [])
            return (PlatformMediaRange(start: start, end: end), trackIDs, { time, frames in
                var result = storyPictures.color(PlatformColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: StoryVideoCollage.size))
                for cell in cells {
                    let image = cell.trackId.flatMap(frames)?.transformed(by: cell.transform) ?? cell.poster
                    let extent = image.extent
                    guard extent.width > 0, extent.height > 0 else { continue }
                    let display = cell.framing.imageFrame(size: extent.size, in: cell.frame, topDown: false)
                    let scale = display.width / extent.width
                    let scaled = image.transformed(by: AffineTransform(scale: scale))
                    let positioned = scaled.transformed(by: AffineTransform(translationByX: display.midX - scaled.extent.midX,
                                                                            byY: display.midY - scaled.extent.midY))
                    result = positioned.cropped(to: cell.frame).composited(over: result)
                }
                let note = note.flatMap { note in
                    frames(note.trackId).map {
                        StoryCreationVideoNote.Frame(image: $0.transformed(by: note.transform), placement: note.placement)
                    }
                }
                return processor.render(result, time + range.lowerBound, note)
            })
        }
        let soundtrackLevels = soundtrack?.insert(in: builder, storyRange: range) ?? [:]
        builder.applyCustomCompositor(renderSize: processor.size, frameDuration: (1, 30), instructions: instructions)
        return StoryVideoComposition(composition: builder.build(), originalAudio: originalAudio, audioLevels: audioLevels,
            soundtrackLevels: soundtrackLevels)
    }
}

extension StoryCreationVideoNote {
    package struct Frame {
        package let image: PlatformPicture
        package var placement: Placement

        package init(image: PlatformPicture, placement: Placement) { (self.image, self.placement) = (image, placement) }

        func composited(over base: PlatformPicture) -> PlatformPicture {
            let rect = placement.drawnFrame(in: base.extent)
            let size = rect.width
            let foreground = StoryDualCameraVideo.fill(image, in: rect, rotation: placement.rotation ?? 0)
            let white = PlatformColor(red: 1, green: 1, blue: 1), black = PlatformColor(red: 0, green: 0, blue: 0)
            let mask = storyPictures.radialGradient((white, black), center: CGPoint(x: rect.midX, y: rect.midY), radii: (size / 2 - 1, size / 2)).cropped(to: rect)
            return foreground.applying(.masked(mask, over: base))
        }
    }

    final class FrameCache {
        let lock = NSLock()
        var frame: (time: Double, image: PlatformPicture?)?
    }

    package func frame(at position: Double) -> Frame? {
        guard let time = timing.noteTime(at: position) else { return nil }
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if cache.frame?.time != time {
            let image = Platform.current.mediaEditing?.inspect(url: file.url).flatMap { info in
                info.hasVideo ? StoryCreationRendering.videoPreview(.url(file.url), at: info.videoStart + time) : nil
            }
            cache.frame = (time, image.map { storyPicture($0) })
        }
        return cache.frame?.image.map { Frame(image: $0, placement: timing.placement ?? .init()) }
    }

    package func compose(base: PlatformMediaSource, range: ClosedRange<Double>, adjustments: StoryCreationDrafts.Adjustments = .init(),
                 canvas: (any StoryCanvasEdits)? = nil, soundtrack: StoryCreationAudioTrack? = nil) -> StoryVideoComposition? {
        guard timing.isValid, let media = Platform.current.mediaEditing else { return nil }
        let orientedSize: CGSize
        let baseStart: Double
        switch base {
        case let .url(url):
            guard let info = media.inspect(url: url), info.hasVideo else { return nil }
            orientedSize = info.orientedSize
            baseStart = info.videoStart
        case let .composition(comp):
            orientedSize = comp.renderSize
            baseStart = 0
        }
        let dualVideo = timing.dualVideo
        let dualProcessor = dualVideo.flatMap {
            StoryCreationRendering.dualVideoFrameProcessor(video: $0, sourceSize: orientedSize, adjustments: adjustments, canvas: canvas)
        }
        guard let processor = dualProcessor?.processor ?? StoryCreationRendering.videoFrameProcessor(size: orientedSize, adjustments: adjustments, canvas: canvas) else { return nil }
        let builder = media.makeCompositionBuilder()
        let requested = PlatformMediaRange(start: range.lowerBound, end: range.upperBound)
        let baseTrack: PlatformMediaTrackInfo?
        switch base {
        case let .url(url):
            baseTrack = builder.insertVideo(from: url, range: requested, at: 0, intoTrack: nil)
        case let .composition(comp):
            baseTrack = builder.insertVideo(from: comp, range: requested, at: 0, intoTrack: nil)
        }
        guard let baseTrack, baseTrack.timeRange.duration > 0 else { return nil }
        let sourceRange = baseTrack.timeRange
        var originalAudio: [Int32]
        switch base {
        case let .url(url):
            originalAudio = builder.insertAllAudio(from: url, range: sourceRange, at: 0)
        case let .composition(comp):
            originalAudio = builder.insertAllAudio(from: comp, range: sourceRange, at: 0)
        }
        var noteID: Int32?
        var noteTransform = AffineTransform.identity
        var noteOffset: Double = 0
        var noteDuration: Double = 0
        if let overlap = timing.overlap(from: sourceRange.start, to: sourceRange.end), dualVideo?.showsInset != false {
            guard let noteInfo = media.inspect(url: file.url), noteInfo.hasVideo else { return nil }
            let startInNote = noteInfo.videoStart + timing.trimStart + overlap.start - timing.start
            let requestedNote = PlatformMediaRange(start: startInNote, duration: overlap.end - overlap.start)
            let noteBounds = PlatformMediaRange(start: noteInfo.videoStart, duration: noteInfo.videoDuration)
            let clip = noteBounds.intersection(requestedNote)
            noteOffset = overlap.start - sourceRange.start
            if clip.duration > 0 {
                guard let inserted = builder.insertVideo(from: file.url, range: clip, at: noteOffset, intoTrack: nil) else { return nil }
                let insetAudio = builder.insertAllAudio(from: file.url, range: clip, at: noteOffset)
                if dualVideo != nil { originalAudio += insetAudio }
                noteID = inserted.trackID
                noteTransform = inserted.preferredTransform
                noteDuration = inserted.timeRange.duration
            }
        }
        let startTime = sourceRange.start
        let insetTimeOffset = startTime - timing.start + timing.trimStart
        let placement = timing.placement ?? .init()
        let baseID = baseTrack.trackID
        let baseTransform = baseTrack.preferredTransform
        let instructions: [(range: PlatformMediaRange, trackIDs: [Int32], render: (Double, (Int32) -> PlatformPicture?) -> PlatformPicture?)] =
            StoryNoteSegment.around(note: noteOffset, noteOffset + noteDuration, from: 0, to: sourceRange.duration).map { segment in
                let inset = segment.showsNote ? noteID : nil
                let insetTransform = noteTransform
                return (PlatformMediaRange(start: segment.start, end: segment.end), [baseID] + (inset.map { [$0] } ?? []), { time, frames in
                    guard let source = frames(baseID) else { return nil }
                    let main = Self.upright(source, transform: baseTransform)
                    let note = inset.flatMap(frames).map {
                        Frame(image: Self.upright($0, transform: insetTransform), placement: placement)
                    }
                    if let dualProcessor {
                        return dualProcessor.render(main: main, inset: note?.image, at: time + startTime - baseStart,
                                                    sourceTime: time + startTime, insetTime: time + insetTimeOffset, placement: placement)
                    }
                    return processor.render(main, time + startTime, note)
                })
            }
        let soundtrackLevels = soundtrack?.insert(in: builder, storyRange: sourceRange.start...sourceRange.end) ?? [:]
        builder.applyCustomCompositor(renderSize: processor.size, frameDuration: (1, 30), instructions: instructions)
        return StoryVideoComposition(composition: builder.build(), originalAudio: originalAudio,
            soundtrackLevels: soundtrackLevels)
    }

    private static func upright(_ frame: PlatformPicture, transform: AffineTransform) -> PlatformPicture {
        let image = frame.transformed(by: transform)
        return image.transformed(by: AffineTransform(translationByX: -image.extent.minX, byY: -image.extent.minY))
    }
}

extension StoryCreationAudioTrack {
    package init?(file: StoryDraftFile, start: Double = 0, maximumDuration: Double, title: String? = nil) {
        guard let info = Platform.current.mediaEditing?.inspect(url: file.url),
              info.hasAudio else { return nil }
        let duration = info.audioDuration
        let sourceStart = info.audioStart
        guard duration.isFinite, duration > 0, sourceStart.isFinite, maximumDuration > 0 else { return nil }
        self.file = file
        self.duration = duration
        self.sourceStart = sourceStart
        self.title = title ?? info.title ?? file.url.deletingPathExtension().lastPathComponent
        self.timing = Timing(start: start, trim: 0...min(duration, maximumDuration))
    }

    package func insert(in builder: PlatformVideoCompositionBuilder, storyRange: ClosedRange<Double>) -> [Int32: Float] {
        guard let clip = timing.clip(in: storyRange, sourceStart: sourceStart) else { return [:] }
        let range = PlatformMediaRange(start: clip.sourceTime, duration: clip.duration)
        let tracks = builder.insertAllAudio(from: file.url, range: range, at: clip.storyTime)
        return Dictionary(uniqueKeysWithValues: tracks.map { ($0, volume) })
    }

    package func waveform() -> [Double] {
        var waveform = StoryWaveform(duration: duration)
        Platform.current.mediaEditing?.readMonoPCM16(url: file.url, sampleRate: 8000) { bytes, timestamp in
            waveform.add(bytes, at: timestamp - sourceStart)
        }
        return waveform.levels
    }

    package static func makePhotoVideo(_ image: PlatformImage, duration: Double) -> Signal<StoryDraftFile?, NoError> {
        return Signal { subscriber in
            let complete: (StoryDraftFile?) -> Void = { subscriber.putNext($0); subscriber.putCompletion() }
            let file = StoryDraftFile.temporary("mp4")
            let size = StoryPhotoVideoSize(imageWidth: image.width)
            guard duration.isFinite, duration > 0, let media = Platform.current.mediaEditing else {
                complete(nil)
                return EmptyDisposable
            }
            let observation = media.writeStillVideo(
                image: image,
                size: CGSize(width: size.width, height: size.height),
                duration: duration,
                fps: Int32(StoryPhotoVideoSize.framesPerSecond),
                to: file.url
            ) { ok in
                complete(ok ? file : nil)
            }
            return ActionDisposable { observation.cancel() }
        } |> runOn(Queue.concurrentDefaultQueue())
    }
}
