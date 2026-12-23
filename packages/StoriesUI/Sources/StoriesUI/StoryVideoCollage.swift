import AVFoundation
import LoomAppKit
import SwiftSignalKit

struct StoryVideoComposition {
    let asset: AVComposition
    let video: AVVideoComposition
    let originalAudio: [AVCompositionTrack]
    var audioLevels: [CMPersistentTrackID: Float] = [:]
    var soundtrackLevels: [CMPersistentTrackID: Float] = [:]

    func audioMix(muted: Bool) -> AVAudioMix? {
        guard muted || !audioLevels.isEmpty || !soundtrackLevels.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = originalAudio.map { track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(muted ? 0 : (audioLevels[track.trackID] ?? 1), at: .zero)
            return parameters
        } + asset.tracks(withMediaType: .audio).compactMap { track in
            guard let volume = soundtrackLevels[track.trackID] else { return nil }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(volume, at: .zero)
            return parameters
        }
        return mix
    }
}

struct StoryCollageTile {
    private final class PosterCache {
        let lock = NSLock()
        var frame: (time: Double, image: CGImage)?
    }

    private let cache = PosterCache()
    let file: StoryDraftFile
    let poster: CGImage
    let videoDuration: Double?
    let videoStart: Double
    var trim: ClosedRange<Double>?
    var framing = StoryCollageFraming()
    var volume: Float = 1
    let hasAudio: Bool

    var displaySize: CGSize { CGSize(width: poster.width, height: poster.height) }

    var playbackVolume: Float {
        return volume.isFinite ? min(1.5, max(0, volume)) : 1
    }

    init?(file: StoryDraftFile) {
        self.file = file
        if let photo = StoryCreationRendering.readPhoto(file.url, maximumPixelSize: 1280) {
            self.poster = photo
            self.videoDuration = nil
            self.videoStart = 0
            self.hasAudio = false
        } else {
            let asset = AVURLAsset(url: file.url)
            guard let track = asset.tracks(withMediaType: .video).first,
                  track.timeRange.duration.seconds.isFinite, track.timeRange.duration.seconds > 0,
                  let frame = StoryCreationRendering.videoPreview(asset, at: track.timeRange.start.seconds) else { return nil }
            self.poster = frame
            self.videoDuration = track.timeRange.duration.seconds
            self.videoStart = track.timeRange.start.seconds
            self.hasAudio = !asset.tracks(withMediaType: .audio).isEmpty
        }
    }

    func finalPoster(for asset: AVAsset, at time: Double) -> CGImage {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if let frame = cache.frame, frame.time == time {
            return frame.image
        }
        let image = StoryCreationRendering.videoPreview(asset, at: time) ?? poster
        cache.frame = (time, image)
        return image
    }

    var range: ClosedRange<Double>? {
        guard let videoDuration else { return nil }
        return StoryCreationRendering.videoRange(duration: videoDuration, start: trim?.lowerBound, end: trim?.upperBound)
    }
}

private struct StoryCollageVideoCell {
    let frame: CGRect
    let trackId: CMPersistentTrackID?
    let transform: CGAffineTransform
    let poster: PlatformPicture
    let framing: StoryCollageFraming

    var frozen: Self {
        return .init(frame: frame, trackId: nil, transform: .identity, poster: poster, framing: framing)
    }
}

struct StoryVideoCollage {
    let grid: StoryPhotoCollage
    let tiles: [StoryCollageTile]

    static let size = CGSize(width: 1080, height: 1920)

    var duration: Double {
        return tiles.compactMap { tile in tile.range.map { $0.upperBound - $0.lowerBound } }.max() ?? 0
    }

    func compose(range: ClosedRange<Double>? = nil, adjustments: StoryCreationDrafts.Adjustments = .init(),
                 canvas: (any StoryCanvasEdits)? = nil, note: StoryCreationVideoNote? = nil, soundtrack: StoryCreationAudioTrack? = nil) -> StoryVideoComposition? {
        let range = range ?? 0...duration
        guard tiles.count == grid.count, range.lowerBound >= 0, range.upperBound <= duration + 0.001,
              range.upperBound > range.lowerBound,
              let processor = StoryCreationRendering.videoFrameProcessor(size: Self.size, adjustments: adjustments, canvas: canvas) else { return nil }
        let size = Self.size
        let asset = AVMutableComposition()
        var originalAudio: [AVCompositionTrack] = []
        var audioLevels: [CMPersistentTrackID: Float] = [:]
        var inputs: [(cell: StoryCollageVideoCell, duration: CMTime)] = []
        for (tile, frame) in zip(tiles, grid.frames(in: CGRect(origin: .zero, size: size))) {
            let rect = CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height)
            guard let tileRange = tile.range else {
                inputs.append((StoryCollageVideoCell(frame: rect, trackId: nil, transform: .identity, poster: storyPicture(tile.poster), framing: tile.framing), .zero))
                continue
            }
            let source = AVURLAsset(url: tile.file.url)
            guard let track = source.tracks(withMediaType: .video).first else { return nil }
            let tileStart = track.timeRange.start + CMTime(seconds: tileRange.lowerBound, preferredTimescale: 600)
            let tileEnd = min(track.timeRange.end, track.timeRange.start + CMTime(seconds: tileRange.upperBound, preferredTimescale: 600))
            let lastFrameTime = max(tileStart.seconds, tileEnd.seconds - 1.0 / 30.0)
            let poster = storyPicture(tile.finalPoster(for: source, at: lastFrameTime))
            let start = tileStart + CMTime(seconds: range.lowerBound, preferredTimescale: 600)
            let end = min(tileEnd, tileStart + CMTime(seconds: range.upperBound, preferredTimescale: 600))
            guard end > start else {
                inputs.append((StoryCollageVideoCell(frame: rect, trackId: nil, transform: .identity, poster: poster, framing: tile.framing), .zero))
                continue
            }
            let clip = CMTimeRange(start: start, end: end)
            guard let output = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  (try? output.insertTimeRange(clip, of: track, at: .zero)) != nil else { return nil }
            let tracks = StoryCreationVideoNote.insertAudio(from: source, range: clip, in: asset, at: .zero)
            originalAudio += tracks
            if tile.playbackVolume != 1 {
                for track in tracks {
                    audioLevels[track.trackID] = tile.playbackVolume
                }
            }
            inputs.append((StoryCollageVideoCell(frame: rect, trackId: output.trackID, transform: track.preferredTransform,
                poster: poster, framing: tile.framing), clip.duration))
        }
        var noteSegment: (trackId: CMPersistentTrackID, transform: CGAffineTransform, placement: StoryCreationVideoNote.Placement, start: CMTime, end: CMTime)?
        if let note, let overlap = note.timing.overlap(from: range.lowerBound, to: range.upperBound),
           let noteTime = note.timing.noteTime(at: overlap.start) {
            let source = AVURLAsset(url: note.file.url)
            guard let track = source.tracks(withMediaType: .video).first,
                  let output = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            let clipStart = track.timeRange.start + CMTime(seconds: noteTime, preferredTimescale: 600)
            let clipEnd = min(track.timeRange.end, clipStart + CMTime(seconds: overlap.end - overlap.start, preferredTimescale: 600))
            let clip = CMTimeRange(start: clipStart, end: clipEnd)
            let position = CMTime(seconds: overlap.start - range.lowerBound, preferredTimescale: 600)
            if clipEnd > clipStart {
                guard (try? output.insertTimeRange(clip, of: track, at: position)) != nil else { return nil }
                _ = StoryCreationVideoNote.insertAudio(from: source, range: clip, in: asset, at: position)
                noteSegment = (output.trackID, track.preferredTransform, note.timing.placement ?? .init(), position, position + clip.duration)
            }
        }
        var boundaries = Set(inputs.map(\.duration) + [.zero])
        if let noteSegment {
            boundaries.insert(noteSegment.start)
            boundaries.insert(noteSegment.end)
        }
        let sorted = boundaries.sorted()
        guard sorted.count > 1 else { return nil }
        let video = AVMutableVideoComposition()
        video.renderSize = processor.size
        video.frameDuration = CMTime(value: 1, timescale: 30)
        video.customVideoCompositorClass = MacVideoCompositor.self
        video.instructions = zip(sorted, sorted.dropFirst()).map { start, end in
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
            return MacVideoInstruction(timeRange: CMTimeRange(start: start, end: end), trackIDs: trackIDs) { time, frames in
                var result = storyPictures.color(PlatformColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: StoryVideoCollage.size))
                for cell in cells {
                    let image = cell.trackId.flatMap(frames)?.transformed(by: cell.transform) ?? cell.poster
                    let extent = image.extent
                    guard extent.width > 0, extent.height > 0 else { continue }
                    let display = cell.framing.imageFrame(size: extent.size, in: cell.frame, topDown: false)
                    let scale = display.width / extent.width
                    let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    let positioned = scaled.transformed(by: CGAffineTransform(translationX: display.midX - scaled.extent.midX,
                                                                              y: display.midY - scaled.extent.midY))
                    result = positioned.cropped(to: cell.frame).composited(over: result)
                }
                let note = note.flatMap { note in
                    frames(note.trackId).map {
                        StoryCreationVideoNote.Frame(image: $0.transformed(by: note.transform), placement: note.placement)
                    }
                }
                return processor.render(result, time.seconds + range.lowerBound, note)
            }
        }
        return StoryVideoComposition(asset: asset, video: video, originalAudio: originalAudio, audioLevels: audioLevels,
            soundtrackLevels: soundtrack?.insert(in: asset, storyRange: range) ?? [:])
    }
}

extension StoryCreationVideoNote {
    struct Frame {
        let image: PlatformPicture
        var placement: Placement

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

    func frame(at position: Double) -> Frame? {
        guard let time = timing.noteTime(at: position) else { return nil }
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if cache.frame?.time != time {
            let asset = AVURLAsset(url: file.url)
            let image = asset.tracks(withMediaType: .video).first.flatMap { track in
                StoryCreationRendering.videoPreview(asset, at: track.timeRange.start.seconds + time)
            }
            cache.frame = (time, image.map { storyPicture($0) })
        }
        return cache.frame?.image.map { Frame(image: $0, placement: timing.placement ?? .init()) }
    }

    func compose(base: AVAsset, range: ClosedRange<Double>, adjustments: StoryCreationDrafts.Adjustments = .init(),
                 canvas: (any StoryCanvasEdits)? = nil, soundtrack: StoryCreationAudioTrack? = nil) -> StoryVideoComposition? {
        guard timing.isValid,
              let baseTrack = base.tracks(withMediaType: .video).first else { return nil }
        let dualVideo = timing.dualVideo
        let orientedSize = CGRect(origin: .zero, size: baseTrack.naturalSize).applying(baseTrack.preferredTransform).standardized.size
        let dualProcessor = dualVideo.flatMap {
            StoryCreationRendering.dualVideoFrameProcessor(video: $0, sourceSize: orientedSize, adjustments: adjustments, canvas: canvas)
        }
        let asset = AVMutableComposition()
        guard let baseLayer = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let processor = dualProcessor?.processor ?? StoryCreationRendering.videoFrameProcessor(size: orientedSize, adjustments: adjustments, canvas: canvas) else { return nil }
        let start = CMTime(seconds: range.lowerBound, preferredTimescale: 600)
        let end = CMTime(seconds: range.upperBound, preferredTimescale: 600)
        let sourceRange = CMTimeRangeGetIntersection(baseTrack.timeRange, otherRange: CMTimeRange(start: start, end: end))
        guard sourceRange.duration > .zero,
              (try? baseLayer.insertTimeRange(sourceRange, of: baseTrack, at: .zero)) != nil else { return nil }

        var originalAudio = Self.insertAudio(from: base, range: sourceRange, in: asset, at: .zero)
        let noteAsset = AVURLAsset(url: file.url)
        var noteID: CMPersistentTrackID?
        var noteTransform = CGAffineTransform.identity
        var noteOffset = CMTime.zero
        var noteDuration = CMTime.zero
        if let overlap = timing.overlap(from: sourceRange.start.seconds, to: sourceRange.end.seconds), dualVideo?.showsInset != false {
            guard let track = noteAsset.tracks(withMediaType: .video).first,
                  let layer = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            let startInNote = track.timeRange.start + CMTime(seconds: timing.trimStart + overlap.start - timing.start, preferredTimescale: 600)
            let requested = CMTimeRange(start: startInNote, duration: CMTime(seconds: overlap.end - overlap.start, preferredTimescale: 600))
            let clip = CMTimeRangeGetIntersection(track.timeRange, otherRange: requested)
            noteOffset = CMTime(seconds: overlap.start, preferredTimescale: 600) - sourceRange.start
            if clip.duration > .zero {
                guard (try? layer.insertTimeRange(clip, of: track, at: noteOffset)) != nil else { return nil }
                let insetAudio = Self.insertAudio(from: noteAsset, range: clip, in: asset, at: noteOffset)
                if dualVideo != nil { originalAudio += insetAudio }
                noteID = layer.trackID
                noteTransform = track.preferredTransform
                noteDuration = clip.duration
            }
        }

        let output = AVMutableVideoComposition()
        output.customVideoCompositorClass = MacVideoCompositor.self
        output.frameDuration = CMTime(value: 1, timescale: 30)
        output.renderSize = processor.size
        let startTime = sourceRange.start.seconds
        let baseStart = baseTrack.timeRange.start.seconds
        let insetTimeOffset = startTime - timing.start + timing.trimStart
        output.instructions = StoryNoteSegment.around(note: noteOffset, noteOffset + noteDuration, from: .zero, to: sourceRange.duration).map { segment in
            let base = baseLayer.trackID
            let baseTransform = baseTrack.preferredTransform
            let inset = segment.showsNote ? noteID : nil
            let insetTransform = noteTransform
            let placement = timing.placement ?? .init()
            return MacVideoInstruction(timeRange: CMTimeRange(start: segment.start, end: segment.end), trackIDs: [base] + (inset.map { [$0] } ?? [])) { moment, frames in
                guard let source = frames(base) else { return nil }
                let main = Self.upright(source, transform: baseTransform)
                let note = inset.flatMap(frames).map {
                    Frame(image: Self.upright($0, transform: insetTransform), placement: placement)
                }
                let time = moment.seconds
                if let dualProcessor {
                    return dualProcessor.render(main: main, inset: note?.image, at: time + startTime - baseStart,
                                                sourceTime: time + startTime, insetTime: time + insetTimeOffset, placement: placement)
                }
                return processor.render(main, time + startTime, note)
            }
        }
        return StoryVideoComposition(asset: asset, video: output, originalAudio: originalAudio,
            soundtrackLevels: soundtrack?.insert(in: asset, storyRange: sourceRange.start.seconds...sourceRange.end.seconds) ?? [:])
    }

    private static func upright(_ frame: PlatformPicture, transform: CGAffineTransform) -> PlatformPicture {
        let image = frame.transformed(by: transform)
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    static func insertAudio(from asset: AVAsset, range: CMTimeRange, in composition: AVMutableComposition, at time: CMTime) -> [AVCompositionTrack] {
        return asset.tracks(withMediaType: .audio).compactMap { track in
            let clip = CMTimeRangeGetIntersection(track.timeRange, otherRange: range)
            guard clip.duration > .zero,
                  let layer = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
                  (try? layer.insertTimeRange(clip, of: track, at: time + clip.start - range.start)) != nil else { return nil }
            return layer
        }
    }
}

extension StoryCreationAudioTrack {
    init?(file: StoryDraftFile, start: Double = 0, maximumDuration: Double, title: String? = nil) {
        let asset = AVURLAsset(url: file.url)
        guard let track = asset.tracks(withMediaType: .audio).first else { return nil }
        let duration = track.timeRange.duration.seconds
        let sourceStart = track.timeRange.start.seconds
        guard duration.isFinite, duration > 0, sourceStart.isFinite, maximumDuration > 0 else { return nil }
        self.file = file
        self.duration = duration
        self.sourceStart = sourceStart
        self.title = title ?? asset.commonMetadata.first { $0.commonKey == .commonKeyTitle }?.stringValue
            ?? file.url.deletingPathExtension().lastPathComponent
        self.timing = Timing(start: start, trim: 0...min(duration, maximumDuration))
    }

    func insert(in asset: AVMutableComposition, storyRange: ClosedRange<Double>) -> [CMPersistentTrackID: Float] {
        guard let clip = timing.clip(in: storyRange, sourceStart: sourceStart) else { return [:] }
        let source = AVURLAsset(url: file.url)
        let range = CMTimeRange(start: CMTime(seconds: clip.sourceTime, preferredTimescale: 600),
                                duration: CMTime(seconds: clip.duration, preferredTimescale: 600))
        let destination = CMTime(seconds: clip.storyTime, preferredTimescale: 600)
        let tracks = StoryCreationVideoNote.insertAudio(from: source, range: range, in: asset, at: destination)
        return Dictionary(uniqueKeysWithValues: tracks.map { ($0.trackID, volume) })
    }

    func waveform() -> [Double] {
        let asset = AVURLAsset(url: file.url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ])
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        var waveform = StoryWaveform(duration: duration)
        while let sample = output.copyNextSampleBuffer(), let data = CMSampleBufferGetDataBuffer(sample) {
            var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(data) / 2 * 2)
            guard !bytes.isEmpty,
                  CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes.count, destination: &bytes) == noErr else { continue }
            waveform.add(bytes, at: CMSampleBufferGetPresentationTimeStamp(sample).seconds - sourceStart)
        }
        return waveform.levels
    }

    static func makePhotoVideo(_ image: CGImage, duration: Double) -> Signal<StoryDraftFile?, NoError> {
        return Signal { subscriber in
            let complete: (StoryDraftFile?) -> Void = { subscriber.putNext($0); subscriber.putCompletion() }

            let file = StoryDraftFile.temporary("mp4")
            let size = StoryPhotoVideoSize(imageWidth: image.width)
            guard duration.isFinite, duration > 0, let writer = try? AVAssetWriter(outputURL: file.url, fileType: .mp4) else {
                complete(nil)
                return EmptyDisposable
            }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height
            ])
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height
            ])
            guard writer.canAdd(input) else {
                complete(nil)
                return EmptyDisposable
            }
            writer.add(input)
            guard writer.startWriting() else {
                complete(nil)
                return EmptyDisposable
            }
            writer.startSession(atSourceTime: .zero)
            var buffer: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            }
            guard let buffer else {
                writer.cancelWriting()
                complete(nil)
                return EmptyDisposable
            }
            storyPictures.renderer(managesColor: true).draw(storyPicture(image, stretchedTo: CGSize(width: size.width, height: size.height)), into: buffer)
            let queue = DispatchQueue(label: "StoryAudioPhotoWriter")
            let frames = StoryPhotoVideoSize.frameCount(duration: duration)
            var index = 0
            var finished = false
            input.requestMediaDataWhenReady(on: queue) {
                guard !finished else { return }
                guard writer.status == .writing else {
                    finished = true
                    complete(nil)
                    return
                }
                while input.isReadyForMoreMediaData, index < frames {
                    guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: CMTimeScale(StoryPhotoVideoSize.framesPerSecond))) else {
                        finished = true
                        writer.cancelWriting()
                        complete(nil)
                        return
                    }
                    index += 1
                }
                if index == frames {
                    finished = true
                    writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))
                    input.markAsFinished()
                    writer.finishWriting {
                        complete(writer.status == .completed ? file : nil)
                    }
                }
            }
            return ActionDisposable {
                queue.async {
                    if writer.status == .writing {
                        writer.cancelWriting()
                    }
                }
            }
        } |> runOn(Queue.concurrentDefaultQueue())
    }
}
