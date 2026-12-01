import Foundation
import AVFoundation
import CoreVideo
import CoreMedia
import AudioToolbox

enum MediaLabFailure: Error, CustomStringConvertible {
    case message(String)

    var description: String {
        switch self {
        case let .message(value): return value
        }
    }
}

func prepareMediaLabFixtures(directory: URL) throws {
    let prores: AVVideoCodecType
    if #available(macOS 10.15, *) { prores = .proRes422HQ }
    else { prores = .proRes422 }
    for (name, codec, width, height, frameCount) in [("h264.mp4", AVVideoCodecType.h264, 1920, 1080, 90), ("hevc.mp4", AVVideoCodecType.hevc, 1920, 1080, 90), ("h264-4k.mp4", AVVideoCodecType.h264, 3840, 2160, 8), ("prores.mov", prores, 320, 240, 4), ("hls-1080p.mp4", AVVideoCodecType.h264, 1920, 1080, 2400), ("hls-720p.mp4", AVVideoCodecType.h264, 1280, 720, 2400)] {
        let url = directory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: codec == prores ? .mov : .mp4)
        if name.hasPrefix("hls-") { writer.movieFragmentInterval = CMTime(value: 2, timescale: 1) }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: codec == prores ? [:] : [AVVideoAverageBitRateKey: 4_000_000, AVVideoMaxKeyFrameIntervalKey: 30]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ])
        guard writer.canAdd(input) else { throw MediaLabFailure.message("Cannot generate \(name)") }
        writer.add(input)
        var channelLayout = AudioChannelLayout()
        channelLayout.mChannelLayoutTag = kAudioChannelLayoutTag_Mono
        let layoutData = Data(bytes: &channelLayout, count: MemoryLayout<AudioChannelLayout>.size)
        let sourceAudio = try mediaLabFixtureAudio(offset: 0, count: 1024)
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000, AVChannelLayoutKey: layoutData], sourceFormatHint: CMSampleBufferGetFormatDescription(sourceAudio))
        guard writer.canAdd(audioInput) else { throw MediaLabFailure.message("Cannot add fixture audio") }
        writer.add(audioInput)
        guard writer.startWriting() else { throw writer.error ?? MediaLabFailure.message("Writer did not start for \(name)") }
        writer.startSession(atSourceTime: .zero)
        let completed = DispatchSemaphore(value: 0)
        var failure: Error?
        let writing = DispatchGroup()
        writing.enter()
        writing.enter()
        let fixtureQueue = DispatchQueue(label: "media.lab.fixture")
        var audioOffset = 0
        let audioCount = name.hasPrefix("hls-") ? frameCount * 1600 : 144000
        audioInput.requestMediaDataWhenReady(on: fixtureQueue) {
            do {
                while audioInput.isReadyForMoreMediaData && audioOffset < audioCount {
                    let count = min(1024, audioCount - audioOffset)
                    let sample = try mediaLabFixtureAudio(offset: audioOffset, count: count)
                    guard audioInput.append(sample) else { throw writer.error ?? MediaLabFailure.message("Appending fixture audio") }
                    audioOffset += count
                }
                if audioOffset == audioCount {
                    audioOffset += 1
                    audioInput.markAsFinished()
                    writing.leave()
                }
            } catch {
                failure = error
                writer.cancelWriting()
                completed.signal()
            }
        }
        var frame = 0
        input.requestMediaDataWhenReady(on: fixtureQueue) {
            while input.isReadyForMoreMediaData && frame < frameCount {
                guard let pool = adaptor.pixelBufferPool else {
                    failure = MediaLabFailure.message("Pixel buffer pool is missing")
                    writer.cancelWriting()
                    completed.signal()
                    return
                }
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer = buffer else {
                    failure = MediaLabFailure.message("Pixel buffer allocation failed")
                    writer.cancelWriting()
                    completed.signal()
                    return
                }
                CVPixelBufferLockBaseAddress(buffer, [])
                let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
                let stride = CVPixelBufferGetBytesPerRow(buffer) / 4
                for y in 0 ..< height {
                    for x in 0 ..< width {
                        let blue = UInt32((x / 8 + frame * 3) % 256)
                        let green = UInt32((y / 4 + frame * 5) % 256)
                        let red = UInt32((x / 16 + y / 8 + frame * 7) % 256)
                        base[y * stride + x] = 0xff00_0000 | (red << 16) | (green << 8) | blue
                        if name.hasPrefix("hls-"), y < 32, x < 256 {
                            base[y * stride + x] = (frame & (1 << (x / 16))) != 0 ? 0xffff_ffff : 0xff00_0000
                        }
                    }
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)) else {
                    failure = writer.error ?? MediaLabFailure.message("Appending fixture frame failed")
                    writer.cancelWriting()
                    completed.signal()
                    return
                }
                frame += 1
            }
            if frame == frameCount {
                frame += 1
                input.markAsFinished()
                writing.leave()
            }
        }
        writing.notify(queue: fixtureQueue) {
            writer.finishWriting { completed.signal() }
        }
        guard completed.wait(timeout: .now() + 120) == .success else {
            writer.cancelWriting()
            throw MediaLabFailure.message("Fixture generation deadline: \(name)")
        }
        if let failure = failure { throw failure }
        guard writer.status == .completed else { throw writer.error ?? MediaLabFailure.message("Fixture generation did not finish") }
        print("Generated \(url.lastPathComponent): \(width)x\(height), \(frameCount) frames, 30 fps, 48kHz AAC audio")
    }
    let source = AVURLAsset(url: directory.appendingPathComponent("h264.mp4"))
    let trimmed = directory.appendingPathComponent("h264-trimmed.mp4")
    try? FileManager.default.removeItem(at: trimmed)
    guard let export = AVAssetExportSession(asset: source, presetName: AVAssetExportPresetPassthrough) else { throw MediaLabFailure.message("Trim fixture export unavailable") }
    export.outputURL = trimmed
    export.outputFileType = .mp4
    export.timeRange = CMTimeRange(start: CMTime(value: 11, timescale: 30), duration: CMTime(value: 1, timescale: 1))
    let completion = DispatchSemaphore(value: 0)
    export.exportAsynchronously { completion.signal() }
    guard completion.wait(timeout: .now() + 60) == .success, export.status == .completed else { throw export.error ?? MediaLabFailure.message("Trim fixture export failed") }
}

func mediaLabFixtureAudio(offset: Int, count: Int) throws -> CMSampleBuffer {
    var description = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr, let format = format else { throw MediaLabFailure.message("Fixture audio format") }
    var block: CMBlockBuffer?
    guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: count * 2, flags: 0, blockBufferOut: &block) == noErr, let block = block else { throw MediaLabFailure.message("Fixture audio block") }
    var samples = (0 ..< count).map { Int16(sin(Double(offset + $0) * 2 * Double.pi * 440 / 48000) * 8000) }
    let status = samples.withUnsafeMutableBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: $0.count) }
    var sample: CMSampleBuffer?
    guard status == noErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count, presentationTimeStamp: CMTime(value: Int64(offset), timescale: 48000), packetDescriptions: nil, sampleBufferOut: &sample) == noErr, let sample = sample else { throw MediaLabFailure.message("Fixture audio sample") }
    return sample
}
