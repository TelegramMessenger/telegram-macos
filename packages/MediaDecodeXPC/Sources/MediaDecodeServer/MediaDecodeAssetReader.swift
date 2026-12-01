import Foundation
import AVFoundation
import CoreImage
import IOSurface
import MediaDecodeXPC
import MediaDecodeFFmpeg

final class MediaDecodeAssetReader {
    static let videoContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    static func audioSettings(channels: Int, sampleRate: Int) -> [String: Any] {
        var settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: channels]
        if sampleRate > 0 {
            settings[AVSampleRateKey] = sampleRate
            settings[AVLinearPCMBitDepthKey] = 16
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = false
            settings[AVLinearPCMIsNonInterleaved] = false
        }
        if sampleRate != 8000 {
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
            settings[AVChannelLayoutKey] = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
        }
        return settings
    }

    static func audioTrackIndex(_ formats: [FourCharCode?], waveform: Bool) -> Int? {
        guard !formats.isEmpty else { return nil }
        return waveform ? 0 : formats.firstIndex(of: kAudioFormatMPEG4AAC) ?? 0
    }
    static func copyTiming(_ sample: CMSampleBuffer, offset: CMTime = .zero, frame: inout MDDecodedFrame) -> Bool {
        let pts = CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(sample), offset)
        let duration = CMSampleBufferGetDuration(sample)
        guard pts.isNumeric, pts.timescale > 0,
              duration.isNumeric || (CMSampleBufferGetImageBuffer(sample) != nil && duration == .invalid) else { return false }
        frame.pts = pts.value
        frame.timescale = pts.timescale
        frame.duration = duration.value
        frame.durationTimescale = duration.timescale
        frame.durationFlags = duration.flags.rawValue
        frame.explicitDuration = true
        return true
    }

    let info: MDMediaInfo
    private let input: MediaDecodeThumbnailInput
    private let reader: AVAssetReader
    private let timeOffset: CMTime
    private let output: AVAssetReaderOutput
    private let storage = NSMutableData(length: MediaDecodeLimits.audioCapacity)!

    init?(file: FileHandle, audio: Bool, options: Data, fileExtension: String) {
        guard let options = MediaDecodeWire.decode(options, count: 5) else { return nil }
        let start = Double(bitPattern: UInt64(bitPattern: options[0]))
        let end = Double(bitPattern: UInt64(bitPattern: options[1]))
        let channels = options[2]
        let sampleRate = options[3]
        let frameRate = options[4]
        guard start.isFinite, end.isFinite, start >= 0, end > start, end <= Double(MediaDecodeLimits.maximumTimeSeconds),
              (1 ... 2).contains(channels), (sampleRate == 0 || (8000 ... 192000).contains(sampleRate)), fileExtension.utf8.count <= 16, (0 ... 240).contains(frameRate),
              let input = MediaDecodeThumbnailInput(file: file) else { return nil }
        self.input = input
        let waveform = audio && sampleRate == 8000
        self.timeOffset = waveform ? CMTime(seconds: start, preferredTimescale: 1_000_000_000) : .zero
        let asset = input.asset(fileExtension: fileExtension)
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTimeMinimum(CMTime(seconds: end, preferredTimescale: 600), asset.duration))
        let tracks = asset.tracks(withMediaType: audio ? .audio : .video)
        let selectedIndex = audio ? Self.audioTrackIndex(tracks.map { $0.formatDescriptions.first.map { CMFormatDescriptionGetMediaSubType($0 as! CMFormatDescription) } }, waveform: sampleRate == 8000) : tracks.indices.first
        guard range.duration > .zero, let selectedIndex else { return nil }
        let selected = tracks[selectedIndex]
        let composition = AVMutableComposition()
        guard let target = composition.addMutableTrack(withMediaType: audio ? .audio : .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        do { try target.insertTimeRange(audio ? CMTimeRangeGetIntersection(range, otherRange: selected.timeRange) : range, of: selected, at: .zero) }
        catch { return nil }
        target.preferredTransform = selected.preferredTransform
        guard let reader = try? AVAssetReader(asset: waveform ? asset : composition) else { return nil }
        self.reader = reader
        var info = MDMediaInfo()
        info.duration = composition.duration.value
        info.durationTimescale = composition.duration.timescale
        info.sampleAspectRatio = 1
        info.transformA = 1; info.transformD = 1
        if audio {
            let nativeRate = selected.formatDescriptions.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0 as! CMFormatDescription)?.pointee.mSampleRate } ?? 44100
            let outputRate = sampleRate == 0 ? nativeRate : Double(sampleRate)
            guard outputRate.isFinite, (8000 ... 192000).contains(outputRate) else { return nil }
            let settings = Self.audioSettings(channels: Int(channels), sampleRate: Int(sampleRate))
            self.output = sampleRate == 8000 ? AVAssetReaderTrackOutput(track: selected, outputSettings: settings) : AVAssetReaderAudioMixOutput(audioTracks: [target], audioSettings: settings)
            info.sampleRate = Int32(outputRate); info.channels = Int32(channels)
        } else {
            let video = AVAssetReaderVideoCompositionOutput(videoTracks: [target], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            let rendering = AVMutableVideoComposition(asset: composition, applyingCIFiltersWithHandler: { request in request.finish(with: request.sourceImage, context: Self.videoContext) })
            if frameRate > 0 { rendering.frameDuration = CMTime(value: 1, timescale: Int32(frameRate)) }
            guard rendering.renderSize.width.isFinite, rendering.renderSize.height.isFinite,
                  rendering.renderSize.width > 0, rendering.renderSize.height > 0,
                  rendering.renderSize.width <= 8192, rendering.renderSize.height <= 8192,
                  rendering.renderSize.width * rendering.renderSize.height <= 16777216 else { return nil }
            info.width = Int32(rendering.renderSize.width); info.height = Int32(rendering.renderSize.height)
            video.videoComposition = rendering
            self.output = video
        }
        self.info = info
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
    }

    deinit {
        reader.cancelReading()
    }

    func read(_ frame: inout MDDecodedFrame) -> Int32 {
        guard let sample = output.copyNextSampleBuffer() else { return reader.status == .completed ? 0 : -1 }
        guard Self.copyTiming(sample, offset: timeOffset, frame: &frame) else { return -1 }
        if let buffer = CMSampleBufferGetImageBuffer(sample) {
            let shared: CVPixelBuffer
            if CVPixelBufferGetIOSurface(buffer) != nil { shared = buffer }
            else {
                var value: CVPixelBuffer?
                let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
                guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &value) == kCVReturnSuccess, let value else { return -1 }
                CVPixelBufferLockBaseAddress(buffer, .readOnly); CVPixelBufferLockBaseAddress(value, [])
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly); CVPixelBufferUnlockBaseAddress(value, []) }
                guard let source = CVPixelBufferGetBaseAddress(buffer), let destination = CVPixelBufferGetBaseAddress(value) else { return -1 }
                for row in 0 ..< height {
                    memcpy(destination.advanced(by: row * CVPixelBufferGetBytesPerRow(value)), source.advanced(by: row * CVPixelBufferGetBytesPerRow(buffer)), width * 4)
                }
                shared = value
            }
            frame.pixelBuffer = Unmanaged.passRetained(shared)
            frame.colorMatrix = 2; frame.colorPrimaries = 1; frame.transferFunction = 1
        } else {
            guard let block = CMSampleBufferGetDataBuffer(sample),
                  let description = CMSampleBufferGetFormatDescription(sample).flatMap({ CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }),
                  let format = MediaDecodePCMFormat(description: description),
                  description.mSampleRate == Double(info.sampleRate), description.mChannelsPerFrame == info.channels else { return -1 }
            frame.audioFormat = format.rawValue
            let size = CMBlockBufferGetDataLength(block)
            guard size == CMSampleBufferGetNumSamples(sample) * Int(info.channels) * format.bytesPerSample, size > 0, size <= MediaDecodeLimits.audioCapacity, CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: storage.mutableBytes) == noErr else { return -1 }
            frame.audioBytes = UnsafePointer(storage.mutableBytes.assumingMemoryBound(to: UInt8.self))
            frame.audioByteCount = Int32(size)
            frame.sampleCount = Int32(CMSampleBufferGetNumSamples(sample))
            frame.sampleRate = info.sampleRate; frame.channels = info.channels
        }
        return 1
    }
}
