import AVFoundation
import PlatformServices

extension CGAffineTransform {
    var affineTransform: AffineTransform {
        AffineTransform(m11: a, m12: b, m21: c, m22: d, tX: tx, tY: ty)
    }
}

private extension PlatformMediaRange {
    var cmTimeRange: CMTimeRange {
        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), duration: CMTime(seconds: duration, preferredTimescale: 600))
    }
}

func macAudioMix(for asset: AVAsset, muted: Bool, trackVolumes: [Int32: Float]) -> AVAudioMix? {
    guard muted || !trackVolumes.isEmpty else { return nil }
    let tracks = asset.tracks(withMediaType: .audio)
    guard !tracks.isEmpty else { return nil }
    let parameters: [AVAudioMixInputParameters] = tracks.compactMap { track in
        let volume: Float
        if let explicit = trackVolumes[track.trackID] {
            volume = explicit
        } else if muted {
            volume = 0
        } else {
            return nil
        }
        let input = AVMutableAudioMixInputParameters(track: track)
        input.setVolume(volume, at: .zero)
        return input
    }
    guard !parameters.isEmpty else { return nil }
    let mix = AVMutableAudioMix()
    mix.inputParameters = parameters
    return mix
}

final class MacVideoComposition: PlatformVideoComposition {
    let asset: AVAsset
    let videoComposition: AVVideoComposition?
    let audioMix: AVAudioMix?

    init(asset: AVAsset, videoComposition: AVVideoComposition? = nil, audioMix: AVAudioMix? = nil) {
        self.asset = asset
        self.videoComposition = videoComposition
        self.audioMix = audioMix
    }

    var duration: Double {
        let value = asset.duration.seconds
        return value.isFinite ? value : 0
    }

    var renderSize: CGSize {
        if let size = videoComposition?.renderSize, size.width > 0, size.height > 0 {
            return size
        }
        guard let track = asset.tracks(withMediaType: .video).first else { return .zero }
        return CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform).standardized.size
    }

    var hasAudio: Bool { !asset.tracks(withMediaType: .audio).isEmpty }

    func withAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) -> PlatformVideoComposition {
        MacVideoComposition(asset: asset, videoComposition: videoComposition, audioMix: macAudioMix(for: asset, muted: muted, trackVolumes: trackVolumes))
    }
}

func macResolveMediaSource(_ source: PlatformMediaSource) -> (asset: AVAsset, videoComposition: AVVideoComposition?, audioMix: AVAudioMix?)? {
    switch source {
    case let .url(url):
        return (AVURLAsset(url: url), nil, nil)
    case let .composition(composition):
        guard let mac = composition as? MacVideoComposition else { return nil }
        return (mac.asset, mac.videoComposition, mac.audioMix)
    }
}

private func filteredVideo(_ asset: AVAsset, size: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?,
                           _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) -> AVMutableVideoComposition {
    let composition = AVMutableVideoComposition.pictures(of: asset, renderer: renderer) { render($0, $1.seconds) }
    if let size { composition.renderSize = size }
    if let frameDuration { composition.frameDuration = CMTime(value: frameDuration.value, timescale: frameDuration.timescale) }
    return composition
}

private final class MacVideoCompositionBuilder: PlatformVideoCompositionBuilder {
    private let asset = AVMutableComposition()
    private var videoTracks: [Int32: AVMutableCompositionTrack] = [:]
    private var audioTracks: [Int32: AVMutableCompositionTrack] = [:]
    private var videoComposition: AVVideoComposition?
    private var cuts: [CMTime] = [.zero]

    private func time(_ seconds: Double) -> CMTime {
        let requested = CMTime(seconds: seconds, preferredTimescale: 600)
        let tick = CMTime(value: 1, timescale: 600)
        let nearest = cuts.min { CMTimeAbsoluteValue($0 - requested) < CMTimeAbsoluteValue($1 - requested) }
        return nearest.flatMap { CMTimeAbsoluteValue($0 - requested) <= tick ? $0 : nil } ?? requested
    }

    private func withTracks<T>(_ source: PlatformMediaSource, _ kind: AVMediaType, _ body: ([AVAssetTrack]) -> T?) -> T? {
        guard let source = macResolveMediaSource(source)?.asset else { return nil }
        return withExtendedLifetime(source) { body(source.tracks(withMediaType: kind)) }
    }

    func insertVideo(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool) -> PlatformMediaTrackInfo? {
        withTracks(source, .video) { tracks in
            guard let track = tracks.first, let (target, clip) = insert(track, range, at: time(destination), intoTrack: trackID) else { return nil }
            if preserveTransform { target.preferredTransform = track.preferredTransform }
            return PlatformMediaTrackInfo(trackID: target.trackID, preferredTransform: track.preferredTransform.affineTransform, naturalSize: track.naturalSize,
                                          timeRange: PlatformMediaRange(start: clip.start.seconds, duration: clip.duration.seconds))
        }
    }

    func insertAudio(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        withTracks(source, .audio) { tracks in
            tracks.first.flatMap { insert($0, range, at: time(destination), intoTrack: trackID)?.target.trackID }
        }
    }

    func insertAllAudio(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double) -> [Int32] {
        let start = time(destination)
        return withTracks(source, .audio) { tracks in
            tracks.compactMap { insert($0, range, at: start, intoTrack: nil, rememberOnFailure: false)?.target.trackID }
        } ?? []
    }

    func applyPictureFilter(renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) {
        videoComposition = filteredVideo(asset, size: renderSize, frameDuration: frameDuration, renderer: renderer, render)
    }

    func applyCustomCompositor(renderSize: CGSize, frameDuration: (value: Int64, timescale: Int32), instructions: [(range: PlatformMediaRange, trackIDs: [Int32], render: (Double, (Int32) -> PlatformPicture?) -> PlatformPicture?)]) {
        let composition = AVMutableVideoComposition()
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: frameDuration.value, timescale: frameDuration.timescale)
        composition.customVideoCompositorClass = MacVideoCompositor.self
        var start = CMTime.zero
        composition.instructions = instructions.enumerated().compactMap { index, item in
            let end = index == instructions.count - 1 ? max(asset.duration, time(item.range.end)) : time(item.range.end)
            guard end > start else { return nil }
            defer { start = end }
            return MacVideoInstruction(timeRange: CMTimeRange(start: start, end: end), trackIDs: item.trackIDs) { time, frames in
                item.render(time.seconds, frames)
            }
        }
        videoComposition = composition
    }

    func build() -> PlatformVideoComposition {
        MacVideoComposition(asset: asset, videoComposition: videoComposition)
    }

    private func insert(_ sourceTrack: AVAssetTrack, _ range: PlatformMediaRange?, at destination: CMTime, intoTrack trackID: Int32?,
                        rememberOnFailure: Bool = true) -> (target: AVMutableCompositionTrack, clip: CMTimeRange)? {
        let requested = range?.cmTimeRange ?? sourceTrack.timeRange
        let clip = CMTimeRangeGetIntersection(sourceTrack.timeRange, otherRange: requested)
        guard clip.duration > .zero else { return nil }
        let video = sourceTrack.mediaType == .video
        let existing = trackID.flatMap { video ? videoTracks[$0] : audioTracks[$0] }
        guard let target = existing ?? asset.addMutableTrack(withMediaType: sourceTrack.mediaType, preferredTrackID: trackID ?? kCMPersistentTrackID_Invalid) else { return nil }
        let start = video ? destination : destination + (clip.start - requested.start)
        let inserted = (try? target.insertTimeRange(clip, of: sourceTrack, at: start)) != nil
        if existing == nil && (inserted || rememberOnFailure) {
            if video { videoTracks[target.trackID] = target } else { audioTracks[target.trackID] = target }
        }
        guard inserted else { return nil }
        if video { cuts += [start, start + clip.duration] }
        return (target, clip)
    }
}

final class MacMediaEditing: PlatformMediaEditing {
    private let pictures = MacPictures()

    func makeCompositionPlayer() -> PlatformMediaPlayer? { nil }

    func inspect(url: URL) -> PlatformMediaInfo? { inspect(url: url, forTrimming: false) }

    func inspect(url: URL, forTrimming: Bool) -> PlatformMediaInfo? {
        let asset = AVURLAsset(url: url)
        let videoTrack = asset.tracks(withMediaType: .video).first
        let audioTrack = forTrimming ? asset.audioForTrimming : asset.tracks(withMediaType: .audio).first
        guard videoTrack != nil || audioTrack != nil else { return nil }
        let rawDuration = asset.duration.seconds
        let duration = rawDuration.isFinite && rawDuration > 0 ? rawDuration : 0
        func seconds(_ time: CMTime?) -> Double {
            guard let time, time.isNumeric else { return 0 }
            return time.seconds
        }
        let orientedSize = videoTrack.map { CGRect(origin: .zero, size: $0.naturalSize).applying($0.preferredTransform).standardized.size } ?? .zero
        let title = asset.commonMetadata.first { $0.commonKey == .commonKeyTitle }?.stringValue
        let metadata = asset.availableMetadataFormats.lazy.flatMap { asset.metadata(forFormat: $0) }
        let locationStrings = Array(metadata.filter {
            $0.commonKey == .commonKeyLocation || $0.identifier == .quickTimeMetadataLocationISO6709 || $0.identifier == .quickTimeUserDataLocationISO6709
        }.compactMap(\.stringValue))
        return PlatformMediaInfo(
            duration: duration,
            videoStart: seconds(videoTrack?.timeRange.start),
            videoDuration: seconds(videoTrack?.timeRange.duration),
            orientedSize: orientedSize,
            hasVideo: videoTrack != nil,
            hasAudio: audioTrack != nil,
            audioStart: seconds(audioTrack?.timeRange.start),
            audioDuration: seconds(audioTrack?.timeRange.duration),
            title: title,
            locationStrings: locationStrings
        )
    }

    func frame(of source: PlatformMediaSource, at seconds: Double, maximumSize: CGSize, tolerance: Double) -> PlatformImage? {
        guard let resolved = macResolveMediaSource(source) else { return nil }
        let generator = AVAssetImageGenerator(asset: resolved.asset)
        generator.appliesPreferredTrackTransform = resolved.videoComposition == nil
        generator.videoComposition = resolved.videoComposition
        generator.maximumSize = maximumSize
        let tol = tolerance <= 0 ? CMTime.zero : CMTime(seconds: tolerance, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tol
        generator.requestedTimeToleranceAfter = tol
        return (try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)).map { PlatformImage($0) }
    }

    func readMonoPCM16(url: URL, sampleRate: Int, handler: (_ bytes: [UInt8], _ timestampSeconds: Double) -> Void) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        guard reader.canAdd(output) else { return }
        reader.add(output)
        guard reader.startReading() else { return }
        while let sample = output.copyNextSampleBuffer(), let data = CMSampleBufferGetDataBuffer(sample) {
            let length = CMBlockBufferGetDataLength(data) / 2 * 2
            guard length > 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: length)
            guard CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: length, destination: &bytes) == noErr else { continue }
            handler(bytes, CMSampleBufferGetPresentationTimeStamp(sample).seconds)
        }
    }

    func writeStillVideo(image: PlatformImage, size: CGSize, duration: Double, fps: Int32, to url: URL, completion: @escaping (Bool) -> Void) -> PlatformCancellable {
        guard let width = Int(exactly: size.width.rounded()), let height = Int(exactly: size.height.rounded()),
              duration > 0, width > 0, height > 0, fps > 0, image.width > 0, image.height > 0,
              let frameCount = Int(exactly: (duration * Double(fps)).rounded(.up)),
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4),
              let adaptor = writer.startFrames(width: width, height: height) else {
            completion(false)
            return PlatformBlockObservation {}
        }
        let input = adaptor.assetWriterInput
        var buffer: CVPixelBuffer?
        if let pool = adaptor.pixelBufferPool {
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        }
        guard let buffer else {
            writer.cancelWriting()
            completion(false)
            return PlatformBlockObservation {}
        }
        let scaled = pictures.picture(image).transformed(by: CGAffineTransform(scaleX: CGFloat(width) / CGFloat(image.width), y: CGFloat(height) / CGFloat(image.height)))
        pictures.renderer(managesColor: true).draw(scaled, into: buffer)
        let queue = DispatchQueue(label: "MacMediaEditing.StillVideo")
        let frames = max(1, frameCount)
        var index = 0
        var finished = false
        input.requestMediaDataWhenReady(on: queue) {
            guard !finished else { return }
            guard writer.status == .writing else {
                finished = true
                completion(false)
                return
            }
            while input.isReadyForMoreMediaData, index < frames {
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: fps)) else {
                    finished = true
                    writer.cancelWriting()
                    completion(false)
                    return
                }
                index += 1
            }
            if index == frames {
                finished = true
                writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))
                input.markAsFinished()
                writer.finishWriting {
                    completion(writer.status == .completed)
                }
            }
        }
        return PlatformBlockObservation {
            queue.async {
                if writer.status == .writing {
                    writer.cancelWriting()
                }
            }
        }
    }

    func makeCompositionBuilder() -> PlatformVideoCompositionBuilder {
        MacVideoCompositionBuilder()
    }

    func makePictureComposition(of source: PlatformMediaSource, renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) -> PlatformVideoComposition {
        let resolved = macResolveMediaSource(source) ?? (AVMutableComposition(), nil, nil)
        let composition = filteredVideo(resolved.asset, size: renderSize, frameDuration: frameDuration, renderer: renderer, render)
        return MacVideoComposition(asset: resolved.asset, videoComposition: composition, audioMix: resolved.audioMix)
    }

    func export(_ source: PlatformMediaSource, to url: URL, fileType: PlatformMediaExportFileType, timeRange: PlatformMediaRange?, optimizeForNetwork: Bool, completion: @escaping (Bool) -> Void) -> PlatformCancellable {
        let avFileType: AVFileType = fileType == .mov ? .mov : .mp4
        guard let resolved = macResolveMediaSource(source),
              let session = AVAssetExportSession(asset: resolved.asset, presetName: AVAssetExportPresetHighestQuality),
              session.supportedFileTypes.contains(avFileType) else {
            completion(false)
            return PlatformBlockObservation {}
        }
        session.outputURL = url
        session.outputFileType = avFileType
        session.shouldOptimizeForNetworkUse = optimizeForNetwork
        session.videoComposition = resolved.videoComposition
        session.audioMix = resolved.audioMix
        if let timeRange {
            session.timeRange = timeRange.cmTimeRange
        }
        session.exportAsynchronously {
            completion(session.status == .completed)
        }
        return PlatformBlockObservation { session.cancelExport() }
    }

    func generateThumbnails(of source: PlatformMediaSource, size: CGSize, times: [Double], reply: @escaping (_ index: Int, _ time: Double, _ image: PlatformImage?) -> Void) -> PlatformCancellable {
        guard !times.isEmpty, let resolved = macResolveMediaSource(source) else {
            return PlatformBlockObservation {}
        }
        let generator = AVAssetImageGenerator(asset: resolved.asset)
        generator.appliesPreferredTrackTransform = resolved.videoComposition == nil
        generator.videoComposition = resolved.videoComposition
        generator.maximumSize = size
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let lock = NSLock()
        var pending: [Int64: [Int]] = [:]
        var values: [NSValue] = []
        values.reserveCapacity(times.count)
        for (index, seconds) in times.enumerated() {
            let cm = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
            pending[cm.value, default: []].append(index)
            values.append(NSValue(time: cm))
        }
        generator.generateCGImagesAsynchronously(forTimes: values) { requested, image, _, result, _ in
            lock.lock()
            let index: Int?
            if var list = pending[requested.value], !list.isEmpty {
                index = list.removeFirst()
                if list.isEmpty { pending.removeValue(forKey: requested.value) } else { pending[requested.value] = list }
            } else {
                index = nil
            }
            lock.unlock()
            guard let index else { return }
            let rendered = result == .succeeded ? image.map { PlatformImage($0) } : nil
            reply(index, times[index], rendered)
        }
        return PlatformBlockObservation { generator.cancelAllCGImageGeneration() }
    }
}
