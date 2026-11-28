import AVFoundation
import CoreImage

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
    let poster: CIImage
    let framing: StoryCollageFraming

    var frozen: Self {
        return .init(frame: frame, trackId: nil, transform: .identity, poster: poster, framing: framing)
    }
}

private final class StoryCollageVideoInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?
    let cells: [StoryCollageVideoCell]
    let note: (trackId: CMPersistentTrackID, transform: CGAffineTransform, placement: StoryCreationVideoNote.Placement)?
    let render: (CIImage, Double, StoryCreationVideoNote.Frame?) -> CIImage

    init(timeRange: CMTimeRange, cells: [StoryCollageVideoCell], note: (CMPersistentTrackID, CGAffineTransform, StoryCreationVideoNote.Placement)?,
         render: @escaping (CIImage, Double, StoryCreationVideoNote.Frame?) -> CIImage) {
        self.timeRange = timeRange
        self.cells = cells
        self.note = note
        self.render = render
        requiredSourceTrackIDs = (cells.compactMap { $0.trackId } + (note.map { [$0.0] } ?? [])).map { NSNumber(value: $0) }
    }
}

final class StoryCollageVideoCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext()
    private let format = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    var sourcePixelBufferAttributes: [String: Any]? { format }
    var requiredPixelBufferAttributesForRenderContext: [String: Any] { format }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? StoryCollageVideoInstruction,
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "StoryVideoCollage", code: 1))
            return
        }
        let bounds = CGRect(origin: .zero, size: request.renderContext.size)
        var result = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: StoryVideoCollage.size))
        for cell in instruction.cells {
            let image = cell.trackId.flatMap { request.sourceFrame(byTrackID: $0) }
                .map { CIImage(cvPixelBuffer: $0).transformed(by: cell.transform) } ?? cell.poster
            let extent = image.extent
            guard extent.width > 0, extent.height > 0 else { continue }
            let display = cell.framing.imageFrame(size: extent.size, in: cell.frame, topDown: false)
            let scale = display.width / extent.width
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let positioned = scaled.transformed(by: CGAffineTransform(translationX: display.midX - scaled.extent.midX,
                                                                      y: display.midY - scaled.extent.midY))
            result = positioned.cropped(to: cell.frame).composited(over: result)
        }
        let note = instruction.note.flatMap { note in
            request.sourceFrame(byTrackID: note.trackId).map {
                StoryCreationVideoNote.Frame(image: CIImage(cvPixelBuffer: $0).transformed(by: note.transform), placement: note.placement)
            }
        }
        result = instruction.render(result, request.compositionTime.seconds, note)
        context.render(result, to: output, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        request.finish(withComposedVideoFrame: output)
    }
}

struct StoryVideoCollage {
    let grid: StoryPhotoCollage
    let tiles: [StoryCollageTile]

    static let size = CGSize(width: 1080, height: 1920)

    var duration: Double {
        return tiles.compactMap { tile in tile.range.map { $0.upperBound - $0.lowerBound } }.max() ?? 0
    }

    func compose(range: ClosedRange<Double>? = nil, zoom: CGFloat = 1, offset: CGPoint = .zero, framing: StoryCreationFraming? = nil, enhance: CGFloat = 0,
                 link: StoryCreationLink? = nil, colors: StoryCreationColorSettings? = nil, canvas: (any StoryCanvasEdits)? = nil,
                 note: StoryCreationVideoNote? = nil, soundtrack: StoryCreationAudioTrack? = nil) -> StoryVideoComposition? {
        let range = range ?? 0...duration
        guard tiles.count == grid.count, range.lowerBound >= 0, range.upperBound <= duration + 0.001,
              range.upperBound > range.lowerBound,
              let processor = StoryCreationRendering.videoFrameProcessor(size: Self.size, zoom: zoom, offset: offset, framing: framing, enhance: enhance,
                  link: link, colors: colors, canvas: canvas) else { return nil }
        let size = Self.size
        let asset = AVMutableComposition()
        var originalAudio: [AVCompositionTrack] = []
        var audioLevels: [CMPersistentTrackID: Float] = [:]
        var inputs: [(cell: StoryCollageVideoCell, duration: CMTime)] = []
        for (tile, frame) in zip(tiles, grid.frames(in: CGRect(origin: .zero, size: size))) {
            let rect = CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height)
            guard let tileRange = tile.range else {
                inputs.append((StoryCollageVideoCell(frame: rect, trackId: nil, transform: .identity, poster: CIImage(cgImage: tile.poster), framing: tile.framing), .zero))
                continue
            }
            let source = AVURLAsset(url: tile.file.url)
            guard let track = source.tracks(withMediaType: .video).first else { return nil }
            let tileStart = track.timeRange.start + CMTime(seconds: tileRange.lowerBound, preferredTimescale: 600)
            let tileEnd = min(track.timeRange.end, track.timeRange.start + CMTime(seconds: tileRange.upperBound, preferredTimescale: 600))
            let lastFrameTime = max(tileStart.seconds, tileEnd.seconds - 1.0 / 30.0)
            let poster = CIImage(cgImage: tile.finalPoster(for: source, at: lastFrameTime))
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
        if let note, note.timing.isValid {
            let start = max(range.lowerBound, note.timing.start)
            let end = min(range.upperBound, note.timing.end)
            if end > start {
                let source = AVURLAsset(url: note.file.url)
                guard let track = source.tracks(withMediaType: .video).first,
                      let output = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
                let clipStart = track.timeRange.start + CMTime(seconds: start - note.timing.start + note.timing.trimStart, preferredTimescale: 600)
                let clipEnd = min(track.timeRange.end, clipStart + CMTime(seconds: end - start, preferredTimescale: 600))
                let clip = CMTimeRange(start: clipStart, end: clipEnd)
                let position = CMTime(seconds: start - range.lowerBound, preferredTimescale: 600)
                if clipEnd > clipStart {
                    guard (try? output.insertTimeRange(clip, of: track, at: position)) != nil else { return nil }
                    _ = StoryCreationVideoNote.insertAudio(from: source, range: clip, in: asset, at: position)
                    noteSegment = (output.trackID, track.preferredTransform, note.timing.placement ?? .init(), position, position + clip.duration)
                }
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
        video.customVideoCompositorClass = StoryCollageVideoCompositor.self
        video.instructions = zip(sorted, sorted.dropFirst()).map { start, end in
            let cells = inputs.map { cell, duration in
                if start >= duration {
                    return cell.frozen
                }
                return cell
            }
            let note = noteSegment.flatMap { segment in
                start >= segment.start && start < segment.end ? (segment.trackId, segment.transform, segment.placement) : nil
            }
            return StoryCollageVideoInstruction(timeRange: CMTimeRange(start: start, end: end), cells: cells, note: note) { image, time, note in
                processor.render(image, time + range.lowerBound, note)
            }
        }
        return StoryVideoComposition(asset: asset, video: video, originalAudio: originalAudio, audioLevels: audioLevels,
            soundtrackLevels: soundtrack?.insert(in: asset, storyRange: range) ?? [:])
    }

}
