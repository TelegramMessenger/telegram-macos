import AVFoundation
import CoreImage

final class StoryVideoInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?
    let base: CMPersistentTrackID?
    let render: (AVAsynchronousVideoCompositionRequest, CVPixelBuffer?) -> CIImage?

    init(timeRange: CMTimeRange, base: CMPersistentTrackID? = nil, trackIDs: [CMPersistentTrackID],
         render: @escaping (AVAsynchronousVideoCompositionRequest, CVPixelBuffer?) -> CIImage?) {
        self.timeRange = timeRange
        self.base = base
        self.requiredSourceTrackIDs = trackIDs.map { NSNumber(value: $0) }
        self.render = render
    }
}

class StoryVideoCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext()
    private let format = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    var sourcePixelBufferAttributes: [String: Any]? { format }
    var requiredPixelBufferAttributesForRenderContext: [String: Any] { format }
    var errorDomain: String { "StoryVideoNote" }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let instruction = request.videoCompositionInstruction as? StoryVideoInstruction
        let source = instruction?.base.flatMap { request.sourceFrame(byTrackID: $0) }
        guard let instruction, instruction.base == nil || source != nil,
              let output = request.renderContext.newPixelBuffer(),
              let image = instruction.render(request, source) else {
            request.finish(with: NSError(domain: errorDomain, code: 1))
            return
        }
        let bounds = CGRect(origin: .zero, size: request.renderContext.size)
        context.render(image, to: output, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        request.finish(withComposedVideoFrame: output)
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
        output.customVideoCompositorClass = StoryVideoCompositor.self
        output.frameDuration = CMTime(value: 1, timescale: 30)
        output.renderSize = processor.size
        let noteEndTime = noteOffset + noteDuration
        let startTime = sourceRange.start.seconds
        let baseStart = baseTrack.timeRange.start.seconds
        let insetTimeOffset = startTime - timing.start + timing.trimStart
        output.instructions = [(CMTime.zero, noteOffset, false), (noteOffset, noteEndTime, true), (noteEndTime, sourceRange.duration, false)].compactMap { from, to, includesNote in
            guard to > from else { return nil }
            let base = baseLayer.trackID
            let baseTransform = baseTrack.preferredTransform
            let inset = includesNote ? noteID : nil
            let insetTransform = noteTransform
            let placement = timing.placement ?? .init()
            return StoryVideoInstruction(timeRange: CMTimeRange(start: from, end: to), base: base, trackIDs: [base] + (inset.map { [$0] } ?? [])) { request, source in
                guard let source else { return nil }
                let main = Self.upright(source, transform: baseTransform)
                let note = inset.flatMap { request.sourceFrame(byTrackID: $0) }.map {
                    Frame(image: Self.upright($0, transform: insetTransform), placement: placement)
                }
                let time = request.compositionTime.seconds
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

    private static func upright(_ buffer: CVPixelBuffer, transform: CGAffineTransform) -> CIImage {
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: transform)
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
