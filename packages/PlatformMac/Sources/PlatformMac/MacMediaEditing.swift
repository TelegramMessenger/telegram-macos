import AVFoundation
import PlatformServices

private extension CGAffineTransform {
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

    var audioTrackIDs: [Int32] { asset.tracks(withMediaType: .audio).map(\.trackID) }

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

private final class MacVideoCompositionBuilder: PlatformVideoCompositionBuilder {
    private let asset = AVMutableComposition()
    private var videoTracks: [Int32: AVMutableCompositionTrack] = [:]
    private var audioTracks: [Int32: AVMutableCompositionTrack] = [:]
    private var videoComposition: AVVideoComposition?
    private var muted = false
    private var trackVolumes: [Int32: Float] = [:]
    private var cuts: [CMTime] = [.zero]

    private func time(_ seconds: Double) -> CMTime {
        let requested = CMTime(seconds: seconds, preferredTimescale: 600)
        let tick = CMTime(value: 1, timescale: 600)
        let nearest = cuts.min { CMTimeAbsoluteValue($0 - requested) < CMTimeAbsoluteValue($1 - requested) }
        return nearest.flatMap { CMTimeAbsoluteValue($0 - requested) <= tick ? $0 : nil } ?? requested
    }

    func insertVideo(from url: URL, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool) -> PlatformMediaTrackInfo? {
        insertVideo(from: AVURLAsset(url: url), range: range, at: destination, intoTrack: trackID, preserveTransform: preserveTransform)
    }

    func insertVideo(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool) -> PlatformMediaTrackInfo? {
        guard let mac = composition as? MacVideoComposition else { return nil }
        return insertVideo(from: mac.asset, range: range, at: destination, intoTrack: trackID, preserveTransform: preserveTransform)
    }

    func insertAudio(from url: URL, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        insertAudio(from: AVURLAsset(url: url), range: range, at: destination, intoTrack: trackID)
    }

    func insertAudio(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        guard let mac = composition as? MacVideoComposition else { return nil }
        return insertAudio(from: mac.asset, range: range, at: destination, intoTrack: trackID)
    }

    func insertAllAudio(from url: URL, range: PlatformMediaRange?, at destination: Double) -> [Int32] {
        insertAllAudio(from: AVURLAsset(url: url), range: range, at: destination)
    }

    func insertAllAudio(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double) -> [Int32] {
        guard let mac = composition as? MacVideoComposition else { return [] }
        return insertAllAudio(from: mac.asset, range: range, at: destination)
    }

    func applyPictureFilter(renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) {
        let composition = AVMutableVideoComposition.pictures(of: asset, renderer: renderer) { picture, time in
            render(picture, time.seconds)
        }
        if let renderSize { composition.renderSize = renderSize }
        if let frameDuration { composition.frameDuration = CMTime(value: frameDuration.value, timescale: frameDuration.timescale) }
        videoComposition = composition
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

    func setAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) {
        self.muted = muted
        self.trackVolumes = trackVolumes
    }

    func build() -> PlatformVideoComposition {
        MacVideoComposition(asset: asset, videoComposition: videoComposition, audioMix: macAudioMix(for: asset, muted: muted, trackVolumes: trackVolumes))
    }

    private func insertVideo(from source: AVAsset, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool) -> PlatformMediaTrackInfo? {
        guard let sourceTrack = source.tracks(withMediaType: .video).first else { return nil }
        let requested = range?.cmTimeRange ?? sourceTrack.timeRange
        let clip = CMTimeRangeGetIntersection(sourceTrack.timeRange, otherRange: requested)
        guard clip.duration > .zero else { return nil }
        let target: AVMutableCompositionTrack
        if let trackID, let existing = videoTracks[trackID] {
            target = existing
        } else {
            guard let created = asset.addMutableTrack(withMediaType: .video, preferredTrackID: trackID ?? kCMPersistentTrackID_Invalid) else { return nil }
            videoTracks[created.trackID] = created
            target = created
        }
        let start = time(destination)
        guard (try? target.insertTimeRange(clip, of: sourceTrack, at: start)) != nil else { return nil }
        cuts += [start, start + clip.duration]
        if preserveTransform {
            target.preferredTransform = sourceTrack.preferredTransform
        }
        return PlatformMediaTrackInfo(
            trackID: target.trackID,
            preferredTransform: sourceTrack.preferredTransform.affineTransform,
            naturalSize: sourceTrack.naturalSize,
            timeRange: PlatformMediaRange(start: clip.start.seconds, duration: clip.duration.seconds)
        )
    }

    private func insertAudio(from source: AVAsset, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        guard let sourceTrack = source.tracks(withMediaType: .audio).first else { return nil }
        let requested = range?.cmTimeRange ?? sourceTrack.timeRange
        let clip = CMTimeRangeGetIntersection(sourceTrack.timeRange, otherRange: requested)
        guard clip.duration > .zero else { return nil }
        let target: AVMutableCompositionTrack
        if let trackID, let existing = audioTracks[trackID] {
            target = existing
        } else {
            guard let created = asset.addMutableTrack(withMediaType: .audio, preferredTrackID: trackID ?? kCMPersistentTrackID_Invalid) else { return nil }
            audioTracks[created.trackID] = created
            target = created
        }
        let targetTime = time(destination) + (clip.start - requested.start)
        guard (try? target.insertTimeRange(clip, of: sourceTrack, at: targetTime)) != nil else { return nil }
        return target.trackID
    }

    private func insertAllAudio(from source: AVAsset, range: PlatformMediaRange?, at destination: Double) -> [Int32] {
        let baseDestination = time(destination)
        return source.tracks(withMediaType: .audio).compactMap { sourceTrack in
            let requested = range?.cmTimeRange ?? sourceTrack.timeRange
            let clip = CMTimeRangeGetIntersection(sourceTrack.timeRange, otherRange: requested)
            guard clip.duration > .zero,
                  let target = asset.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
                  (try? target.insertTimeRange(clip, of: sourceTrack, at: baseDestination + (clip.start - requested.start))) != nil else { return nil }
            audioTracks[target.trackID] = target
            return target.trackID
        }
    }
}

final class MacMediaEditing: PlatformMediaEditing {
    private let pictures = MacPictures()

    func inspect(url: URL) -> PlatformMediaInfo? {
        let asset = AVURLAsset(url: url)
        let videoTrack = asset.tracks(withMediaType: .video).first
        let audioTrack = asset.tracks(withMediaType: .audio).first
        guard videoTrack != nil || audioTrack != nil else { return nil }
        let rawDuration = asset.duration.seconds
        let duration = rawDuration.isFinite && rawDuration > 0 ? rawDuration : 0
        let videoStart = videoTrack.map { $0.timeRange.start.seconds.isFinite ? $0.timeRange.start.seconds : 0 } ?? 0
        let videoDuration = videoTrack.map { $0.timeRange.duration.seconds.isFinite ? $0.timeRange.duration.seconds : 0 } ?? 0
        let orientedSize = videoTrack.map { CGRect(origin: .zero, size: $0.naturalSize).applying($0.preferredTransform).standardized.size } ?? .zero
        let audioStart = audioTrack.map { $0.timeRange.start.seconds.isFinite ? $0.timeRange.start.seconds : 0 } ?? 0
        let audioDuration = audioTrack.map { $0.timeRange.duration.seconds.isFinite ? $0.timeRange.duration.seconds : 0 } ?? 0
        let title = asset.commonMetadata.first { $0.commonKey == .commonKeyTitle }?.stringValue
        let metadata = asset.availableMetadataFormats.lazy.flatMap { asset.metadata(forFormat: $0) }
        let locationStrings = Array(metadata.filter {
            $0.commonKey == .commonKeyLocation || $0.identifier == .quickTimeMetadataLocationISO6709 || $0.identifier == .quickTimeUserDataLocationISO6709
        }.compactMap(\.stringValue))
        return PlatformMediaInfo(
            duration: duration,
            videoStart: videoStart,
            videoDuration: videoDuration,
            orientedSize: orientedSize,
            hasVideo: videoTrack != nil,
            hasAudio: audioTrack != nil,
            audioStart: audioStart,
            audioDuration: audioDuration,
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
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard duration.isFinite, duration > 0, width > 0, height > 0, fps > 0, image.width > 0, image.height > 0,
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            completion(false)
            return PlatformBlockObservation {}
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else {
            completion(false)
            return PlatformBlockObservation {}
        }
        writer.add(input)
        guard writer.startWriting() else {
            completion(false)
            return PlatformBlockObservation {}
        }
        writer.startSession(atSourceTime: .zero)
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
        let frames = max(1, Int((duration * Double(fps)).rounded(.up)))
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
        let composition = AVMutableVideoComposition.pictures(of: resolved.asset, renderer: renderer) { picture, time in
            render(picture, time.seconds)
        }
        if let renderSize { composition.renderSize = renderSize }
        if let frameDuration { composition.frameDuration = CMTime(value: frameDuration.value, timescale: frameDuration.timescale) }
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
