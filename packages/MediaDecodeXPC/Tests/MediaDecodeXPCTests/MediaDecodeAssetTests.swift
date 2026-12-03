import XCTest
import Foundation
import AVFoundation
import CoreImage
import MediaDecodeFFmpeg
import MediaDecodeXPC
@testable import MediaDecodeServer

final class MediaDecodeAssetTests: XCTestCase {
    func testExportPCMSettingsMatchBetaDefaultsWithoutForcingQuantization() {
        let settings = MediaDecodeAssetReader.audioSettings(channels: 2, sampleRate: 0)
        XCTAssertEqual(settings[AVFormatIDKey] as? UInt32, kAudioFormatLinearPCM)
        XCTAssertEqual(settings[AVNumberOfChannelsKey] as? Int, 2)
        XCTAssertNil(settings[AVSampleRateKey])
        XCTAssertNil(settings[AVLinearPCMBitDepthKey])
        XCTAssertNil(settings[AVLinearPCMIsFloatKey])
        XCTAssertNil(settings[AVLinearPCMIsNonInterleaved])
        let waveform = MediaDecodeAssetReader.audioSettings(channels: 1, sampleRate: 8000)
        XCTAssertEqual(waveform[AVLinearPCMBitDepthKey] as? Int, 16)
        XCTAssertEqual(waveform[AVSampleRateKey] as? Int, 8000)
    }

    func testVideoCompositionSampleWithUnspecifiedDurationIsAccepted() throws {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let pixel = try XCTUnwrap(buffer)
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixel, formatDescriptionOut: &format), noErr)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: 1, timescale: 30), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixel, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample), noErr)
        var frame = MDDecodedFrame()
        XCTAssertTrue(MediaDecodeAssetReader.copyTiming(try XCTUnwrap(sample), frame: &frame))
        XCTAssertEqual(frame.pts, 1)
        XCTAssertEqual(frame.timescale, 30)
        XCTAssertEqual(frame.durationFlags, CMTime.invalid.flags.rawValue)
        XCTAssertEqual(frame.durationTimescale, 0)
        XCTAssertTrue(MediaDecodeAssetReader.copyTiming(try XCTUnwrap(sample), offset: CMTime(value: 1, timescale: 60), frame: &frame))
        XCTAssertEqual(CMTime(value: frame.pts, timescale: frame.timescale), CMTime(value: 1, timescale: 60))
    }

    func testTrimmedExportAudioRetainsNativeDefaultPCMBytes() throws {
        let url = root.appendingPathComponent("packages/ObjcUtils/Tests/ObjcUtilsTests/Fixtures/artist-only.m4a")
        let asset = AVURLAsset(url: url)
        let track = try XCTUnwrap(asset.tracks(withMediaType: .audio).first)
        let composition = AVMutableComposition()
        let target = try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        let range = CMTimeRange(start: CMTime(value: 150, timescale: 600), duration: CMTime(value: 600, timescale: 600))
        try target.insertTimeRange(CMTimeRangeGetIntersection(range, otherRange: track.timeRange), of: track, at: .zero)
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 2, AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)]
        let control = try AVAssetReader(asset: composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [target], audioSettings: settings)
        output.alwaysCopiesSampleData = false
        control.add(output)
        guard control.startReading(), let first = output.copyNextSampleBuffer() else {
            if ProcessInfo.processInfo.environment["MEDIA_BACKEND_SKIP_SURFACE_TESTS"] == "0" { XCTFail("Native export audio control failed"); return }
            throw XCTSkip("Native export audio unavailable")
        }
        let options = MediaDecodeWire.encode([Int64(bitPattern: 0.25.bitPattern), Int64(bitPattern: 1.25.bitPattern), 2, 0, 0])
        let isolated = try XCTUnwrap(MediaDecodeAssetReader(file: FileHandle(forReadingFrom: url), audio: true, options: options, fileExtension: "m4a"))
        var sample: CMSampleBuffer? = first
        while let value = sample {
            var frame = MDDecodedFrame()
            XCTAssertEqual(isolated.read(&frame), 1)
            let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(value))
            var expected = Data(count: CMBlockBufferGetDataLength(block))
            XCTAssertEqual(expected.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }, noErr)
            let actual = Data(bytes: try XCTUnwrap(frame.audioBytes), count: Int(frame.audioByteCount))
            XCTAssertEqual(actual, expected)
            XCTAssertEqual(CMTime(value: frame.pts, timescale: frame.timescale), CMSampleBufferGetPresentationTimeStamp(value))
            let description = try XCTUnwrap(CMSampleBufferGetFormatDescription(value).flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee })
            XCTAssertEqual(MediaDecodePCMFormat(rawValue: frame.audioFormat), MediaDecodePCMFormat(description: description))
            MDDecodedFrameRelease(&frame)
            sample = output.copyNextSampleBuffer()
        }
        var frame = MDDecodedFrame()
        XCTAssertEqual(isolated.read(&frame), 0)
    }

    func testTrimmedH264VideoMatchesNativeComposition() throws {
        let url = root.appendingPathComponent("tools/tests/video-playback/fixtures/h264.mp4")
        let asset = AVURLAsset(url: url)
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        let composition = AVMutableComposition()
        let target = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try target.insertTimeRange(CMTimeRange(start: CMTime(value: 150, timescale: 600), duration: CMTime(value: 600, timescale: 600)), of: track, at: .zero)
        target.preferredTransform = track.preferredTransform
        let control = try AVAssetReader(asset: composition)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [target], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.videoComposition = AVMutableVideoComposition(asset: composition, applyingCIFiltersWithHandler: { $0.finish(with: $0.sourceImage, context: MediaDecodeAssetReader.videoContext) })
        control.add(output)
        guard control.startReading(), let first = output.copyNextSampleBuffer() else {
            if ProcessInfo.processInfo.environment["MEDIA_BACKEND_SKIP_SURFACE_TESTS"] == "0" { XCTFail("Native trimmed control failed: \(String(describing: control.error))"); return }
            throw XCTSkip("Native composition control unavailable")
        }
        let options = MediaDecodeWire.encode([Int64(bitPattern: 0.25.bitPattern), Int64(bitPattern: 1.25.bitPattern), 2, 0, 0])
        let isolated = try XCTUnwrap(MediaDecodeAssetReader(file: FileHandle(forReadingFrom: url), audio: false, options: options, fileExtension: "mp4"))
        var current: CMSampleBuffer? = first
        var count = 0
        while let sample = current {
            var frame = MDDecodedFrame()
            XCTAssertEqual(isolated.read(&frame), 1)
            XCTAssertNotNil(frame.pixelBuffer)
            XCTAssertEqual(frame.pts, CMSampleBufferGetPresentationTimeStamp(sample).value)
            XCTAssertEqual(frame.duration, CMSampleBufferGetDuration(sample).value)
            MDDecodedFrameRelease(&frame)
            count += 1
            current = output.copyNextSampleBuffer()
        }
        XCTAssertGreaterThan(count, 0)
        var frame = MDDecodedFrame()
        XCTAssertEqual(isolated.read(&frame), 0)
    }

    func testDescriptorAssetUsesAnOwnedLocalSnapshotAndRemovesIt() throws {
        let source = root.appendingPathComponent("tools/tests/video-playback/fixtures/h264.mp4")
        let file = try FileHandle(forReadingFrom: source)
        var input = try XCTUnwrap(MediaDecodeThumbnailInput(file: file)) as MediaDecodeThumbnailInput?
        let url = try XCTUnwrap(input).asset(fileExtension: "mp4").url
        XCTAssertTrue(url.isFileURL)
        guard url.isFileURL else { return }
        XCTAssertNotEqual(url, source)
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: source))
        input = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testWaveformsKeepTheFirstTrackWhileExportsPreferAAC() {
        let formats: [FourCharCode?] = [kAudioFormatMPEGLayer3, kAudioFormatMPEG4AAC]
        XCTAssertEqual(MediaDecodeAssetReader.audioTrackIndex(formats, waveform: true), 0)
        XCTAssertEqual(MediaDecodeAssetReader.audioTrackIndex(formats, waveform: false), 1)
        XCTAssertEqual(MediaDecodeAssetReader.audioTrackIndex([nil, kAudioFormatMPEGLayer3], waveform: false), 0)
        XCTAssertNil(MediaDecodeAssetReader.audioTrackIndex([], waveform: true))
    }

    func testExportColorConversionMatchesTheBetaContext() throws {
        let bytes = Data([20, 80, 140, 255, 240, 160, 40, 255])
        let source = CIImage(bitmapData: bytes, bytesPerRow: 8, size: CGSize(width: 2, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.displayP3))
        let baseline = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var expected = Data(count: 8)
        var actual = Data(count: 8)
        expected.withUnsafeMutableBytes { baseline.render(source, toBitmap: $0.baseAddress!, rowBytes: 8, bounds: source.extent, format: .RGBA8, colorSpace: nil) }
        actual.withUnsafeMutableBytes { MediaDecodeAssetReader.videoContext.render(source, toBitmap: $0.baseAddress!, rowBytes: 8, bounds: source.extent, format: .RGBA8, colorSpace: nil) }
        XCTAssertEqual(actual, expected)
    }

    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testM4AMetadataThroughDescriptorMatchesReceivedFileTags() throws {
        for name in ["artist-only", "artist-and-album-artist"] {
            let url = root.appendingPathComponent("packages/ObjcUtils/Tests/ObjcUtilsTests/Fixtures/\(name).m4a")
            let file = try FileHandle(forReadingFrom: url)
            let result = try XCTUnwrap(MediaDecodeMetadataProbe(file: file, fileExtension: "m4a"))
            XCTAssertEqual(result.title, "Metadata Test")
            XCTAssertEqual(result.performer, "Test Artist")
            let asset = AVURLAsset(url: url)
            XCTAssertEqual(Double(bitPattern: UInt64(bitPattern: result.values[0])), asset.duration.seconds)
            XCTAssertEqual(result.values[7], 0)
            XCTAssertEqual(result.values[8], 1)
        }
    }

    func testAssetReaderRejectsInvalidOptionsBeforeParsing() throws {
        let file = try FileHandle(forReadingFrom: root.appendingPathComponent("tools/tests/video-playback/fixtures/h264.mp4"))
        for options in [[], [0, 0, 2, 44100, 0], [0, Int64(bitPattern: Double.infinity.bitPattern), 2, 44100, 0], [0, Int64(bitPattern: 1.0.bitPattern), 3, 44100, 0], [0, Int64(bitPattern: 1.0.bitPattern), 2, 44100, 241]] as [[Int64]] {
            XCTAssertNil(MediaDecodeAssetReader(file: file, audio: false, options: MediaDecodeWire.encode(options), fileExtension: "mp4"))
        }
    }

    func testWaveformPCMMatchesUnchangedAVFoundationReader() throws {
        let url = root.appendingPathComponent("packages/ObjcUtils/Tests/ObjcUtilsTests/Fixtures/artist-only.m4a")
        let asset = AVURLAsset(url: url)
        let track = try XCTUnwrap(asset.tracks(withMediaType: .audio).first)
        let baseline = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false])
        baseline.add(output)
        guard baseline.startReading(), let first = output.copyNextSampleBuffer() else {
            if ProcessInfo.processInfo.environment["MEDIA_BACKEND_SKIP_SURFACE_TESTS"] == "0" { XCTFail("Signed-driver native control must decode"); return }
            throw XCTSkip("AVFoundation control decoder unavailable")
        }
        let options = MediaDecodeWire.encode([0, Int64(bitPattern: asset.duration.seconds.bitPattern), 1, 8000, 0])
        let file = try FileHandle(forReadingFrom: url)
        let isolated = try XCTUnwrap(MediaDecodeAssetReader(file: file, audio: true, options: options, fileExtension: "m4a"))
        var expected = Data()
        var current: CMSampleBuffer? = first
        while let sample = current {
            let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(sample))
            var bytes = Data(count: CMBlockBufferGetDataLength(block))
            XCTAssertEqual(bytes.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }, noErr)
            expected.append(bytes)
            current = output.copyNextSampleBuffer()
        }
        var actual = Data()
        for _ in 0 ..< 10000 {
            var frame = MDDecodedFrame()
            let status = isolated.read(&frame)
            if status == 0 { break }
            XCTAssertEqual(status, 1)
            guard status == 1, let bytes = frame.audioBytes else { break }
            XCTAssertEqual(frame.sampleRate, 8000); XCTAssertEqual(frame.channels, 1)
            actual.append(Data(bytes: bytes, count: Int(frame.audioByteCount)))
            MDDecodedFrameRelease(&frame)
        }
        XCTAssertFalse(actual.isEmpty)
        XCTAssertEqual(actual, expected)
    }
}
