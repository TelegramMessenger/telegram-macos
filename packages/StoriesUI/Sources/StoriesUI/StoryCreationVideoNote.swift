import AVFoundation
import CoreImage

private final class StoryVideoNoteInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?
    let base: CMPersistentTrackID
    let note: CMPersistentTrackID?
    let baseTransform: CGAffineTransform
    let noteTransform: CGAffineTransform
    let renderBase: (CIImage, Double, StoryCreationVideoNote.Frame?) -> CIImage
    let notePlacement: StoryCreationVideoNote.Placement

    init(range: CMTimeRange, base: CMPersistentTrackID, note: CMPersistentTrackID?, baseTransform: CGAffineTransform, noteTransform: CGAffineTransform, notePlacement: StoryCreationVideoNote.Placement, renderBase: @escaping (CIImage, Double, StoryCreationVideoNote.Frame?) -> CIImage) {
        timeRange = range
        self.base = base
        self.note = note
        self.baseTransform = baseTransform
        self.noteTransform = noteTransform
        self.notePlacement = notePlacement
        self.renderBase = renderBase
        requiredSourceTrackIDs = ([base] + (note.map { [$0] } ?? [])).map { NSNumber(value: $0) }
    }
}

final class StoryVideoNoteCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext()
    private let format = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    var sourcePixelBufferAttributes: [String: Any]? { format }
    var requiredPixelBufferAttributesForRenderContext: [String: Any] { format }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? StoryVideoNoteInstruction,
              let source = request.sourceFrame(byTrackID: instruction.base),
              let target = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "StoryVideoNote", code: 1))
            return
        }
        let note = instruction.note.flatMap { request.sourceFrame(byTrackID: $0) }.map {
            StoryCreationVideoNote.Frame(image: upright($0, transform: instruction.noteTransform), placement: instruction.notePlacement)
        }
        let image = instruction.renderBase(upright(source, transform: instruction.baseTransform), request.compositionTime.seconds, note)
        let bounds = CGRect(origin: .zero, size: request.renderContext.size)
        context.render(image, to: target, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        request.finish(withComposedVideoFrame: target)
    }

    private func upright(_ buffer: CVPixelBuffer, transform: CGAffineTransform) -> CIImage {
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: transform)
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }
}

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

struct StoryCreationVideoNote {
    struct Frame {
        let image: CIImage
        var placement: Placement

        func composited(over base: CIImage) -> CIImage {
            let crop = base.extent
            let frame = placement.frame(in: crop.size)
            let size = frame.width
            let rect = CGRect(x: crop.minX + frame.minX, y: crop.maxY - frame.maxY, width: size, height: size)
            let foreground = StoryDualCameraVideo.fill(image, in: rect, rotation: placement.rotation ?? 0)
            if let mask = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: rect.midX, y: rect.midY),
                "inputRadius0": size / 2 - 1,
                "inputRadius1": size / 2,
                "inputColor0": CIColor.white,
                "inputColor1": CIColor.black
            ])?.outputImage?.cropped(to: rect) {
                return foreground.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: base,
                    kCIInputMaskImageKey: mask
                ])
            }
            return base
        }
    }

    struct Placement: Codable, Equatable {
        var center = CGPoint(x: 0.805, y: 0.204375)
        var widthFraction: CGFloat = 0.3
        var rotation: CGFloat?

        func frame(in canvas: CGSize, constrained: Bool = true) -> CGRect {
            guard canvas.width > 0, canvas.height > 0 else { return .zero }
            let widthFraction = widthFraction.isFinite ? widthFraction : 0.3
            let fraction = constrained ? min(0.65, max(0.15, widthFraction)) : max(0, widthFraction)
            let width = canvas.width * fraction
            let size = constrained ? min(canvas.height, width) : width
            let x = center.x.isFinite ? center.x : Self().center.x
            let y = center.y.isFinite ? center.y : Self().center.y
            let rect = CGRect(x: x * canvas.width - size / 2, y: y * canvas.height - size / 2, width: size, height: size)
            guard constrained else { return rect }
            return CGRect(x: min(canvas.width - size, max(0, rect.minX)),
                y: min(canvas.height - size, max(0, rect.minY)), width: size, height: size)
        }
    }

    struct Timing: Codable, Equatable {
        var start: Double
        let duration: Double
        var trimStart: Double = 0
        var trimEnd: Double
        var placement: Placement?
        var dualVideo: StoryDualCameraVideo?

        var isValid: Bool {
            return start.isFinite && duration.isFinite && trimStart.isFinite && trimEnd.isFinite
                && start >= 0 && trimStart >= 0 && trimEnd <= duration && trimEnd > trimStart
        }

        var end: Double { start + trimEnd - trimStart }
    }

    private final class FrameCache {
        let lock = NSLock()
        var frame: (time: Double, image: CIImage?)?
    }

    private let cache = FrameCache()
    let file: StoryDraftFile
    var timing: Timing

    func frame(at position: Double) -> Frame? {
        guard timing.isValid, position >= timing.start, position < timing.end else { return nil }
        let time = position - timing.start + timing.trimStart
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if cache.frame?.time != time {
            let asset = AVURLAsset(url: file.url)
            let image = asset.tracks(withMediaType: .video).first.flatMap { track in
                StoryCreationRendering.videoPreview(asset, at: track.timeRange.start.seconds + time)
            }
            cache.frame = (time, image.map { CIImage(cgImage: $0) })
        }
        return cache.frame?.image.map { Frame(image: $0, placement: timing.placement ?? .init()) }
    }

    func compose(base: AVAsset, range: ClosedRange<Double>, zoom: CGFloat, offset: CGPoint, framing: StoryCreationFraming? = nil, enhance: CGFloat,
                 link: StoryCreationLink?, colors: StoryCreationColorSettings?, canvas: (any StoryCanvasEdits)? = nil, soundtrack: StoryCreationAudioTrack? = nil) -> StoryVideoComposition? {
        guard timing.isValid,
              let baseTrack = base.tracks(withMediaType: .video).first else { return nil }
        let dualVideo = timing.dualVideo
        let orientedSize = CGRect(origin: .zero, size: baseTrack.naturalSize).applying(baseTrack.preferredTransform).standardized.size
        let dualProcessor = dualVideo.flatMap {
            StoryCreationRendering.dualVideoFrameProcessor(video: $0, sourceSize: orientedSize, zoom: zoom, offset: offset,
                                                            framing: framing, enhance: enhance, link: link, colors: colors, canvas: canvas)
        }
        let asset = AVMutableComposition()
        guard let baseLayer = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let processor = dualProcessor?.processor ?? StoryCreationRendering.videoFrameProcessor(size: orientedSize, zoom: zoom, offset: offset,
                framing: framing, enhance: enhance, link: link, colors: colors, canvas: canvas) else { return nil }
        let start = CMTime(seconds: range.lowerBound, preferredTimescale: 600)
        let end = CMTime(seconds: range.upperBound, preferredTimescale: 600)
        let sourceRange = CMTimeRangeGetIntersection(baseTrack.timeRange, otherRange: CMTimeRange(start: start, end: end))
        guard sourceRange.duration > .zero,
              (try? baseLayer.insertTimeRange(sourceRange, of: baseTrack, at: .zero)) != nil else { return nil }

        var originalAudio = Self.insertAudio(from: base, range: sourceRange, in: asset, at: .zero)
        let noteAsset = AVURLAsset(url: file.url)
        let noteStart = max(sourceRange.start.seconds, timing.start)
        let noteEnd = min(sourceRange.end.seconds, timing.end)
        var noteID: CMPersistentTrackID?
        var noteTransform = CGAffineTransform.identity
        var noteOffset = CMTime.zero
        var noteDuration = CMTime.zero
        if noteEnd > noteStart, dualVideo?.showsInset != false {
            guard let track = noteAsset.tracks(withMediaType: .video).first,
                  let layer = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            let startInNote = track.timeRange.start + CMTime(seconds: timing.trimStart + noteStart - timing.start, preferredTimescale: 600)
            let requested = CMTimeRange(start: startInNote, duration: CMTime(seconds: noteEnd - noteStart, preferredTimescale: 600))
            let clip = CMTimeRangeGetIntersection(track.timeRange, otherRange: requested)
            noteOffset = CMTime(seconds: noteStart, preferredTimescale: 600) - sourceRange.start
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
        output.customVideoCompositorClass = StoryVideoNoteCompositor.self
        output.frameDuration = CMTime(value: 1, timescale: 30)
        output.renderSize = processor.size
        let noteEndTime = noteOffset + noteDuration
        let startTime = sourceRange.start.seconds
        let baseStart = baseTrack.timeRange.start.seconds
        let insetTimeOffset = startTime - timing.start + timing.trimStart
        output.instructions = [(CMTime.zero, noteOffset, false), (noteOffset, noteEndTime, true), (noteEndTime, sourceRange.duration, false)].compactMap { from, to, includesNote in
            guard to > from else { return nil }
            return StoryVideoNoteInstruction(range: CMTimeRange(start: from, end: to), base: baseLayer.trackID,
                note: includesNote ? noteID : nil, baseTransform: baseTrack.preferredTransform, noteTransform: noteTransform, notePlacement: timing.placement ?? .init(), renderBase: { image, time, note in
                    if let dualProcessor {
                        return dualProcessor.render(main: image, inset: note?.image, at: time + startTime - baseStart,
                                                    sourceTime: time + startTime, insetTime: time + insetTimeOffset,
                                                    placement: timing.placement ?? .init())
                    }
                    return processor.render(image, time + startTime, note)
                })
        }
        return StoryVideoComposition(asset: asset, video: output, originalAudio: originalAudio,
            soundtrackLevels: soundtrack?.insert(in: asset, storyRange: sourceRange.start.seconds...sourceRange.end.seconds) ?? [:])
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
