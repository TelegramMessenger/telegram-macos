import AVFoundation
import LoomAppKit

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
        let image: PlatformPicture
        var placement: Placement

        func composited(over base: PlatformPicture) -> PlatformPicture {
            let crop = base.extent
            let frame = placement.frame(in: crop.size)
            let size = frame.width
            let rect = CGRect(x: crop.minX + frame.minX, y: crop.maxY - frame.maxY, width: size, height: size)
            let foreground = StoryDualCameraVideo.fill(image, in: rect, rotation: placement.rotation ?? 0)
            let white = PlatformColor(red: 1, green: 1, blue: 1), black = PlatformColor(red: 0, green: 0, blue: 0)
            let mask = storyPictures.radialGradient((white, black), center: CGPoint(x: rect.midX, y: rect.midY), radii: (size / 2 - 1, size / 2)).cropped(to: rect)
            return foreground.applying(.masked(mask, over: base))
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
        var frame: (time: Double, image: PlatformPicture?)?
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
        output.customVideoCompositorClass = MacVideoCompositor.self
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
            return MacVideoInstruction(timeRange: CMTimeRange(start: from, end: to), trackIDs: [base] + (inset.map { [$0] } ?? [])) { moment, frames in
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
