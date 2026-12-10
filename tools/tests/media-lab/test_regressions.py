from pathlib import Path
import os
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
LAB = ROOT / "packages/MediaDecodeXPC/Sources/MediaDecodeLab"


class LabRegressionTests(unittest.TestCase):
    def test_thumbnail_visual_metrics_measure_canonical_srgb_components(self):
        source = (LAB / 'Thumbnail.swift').read_text()
        comparison = 'func mediaLabThumbnailDifference' + source.split('func mediaLabThumbnailDifference', 1)[1].split('func mediaLabThumbnailRecovery', 1)[0]
        output = self.compile_and_run([LAB / 'ThumbnailMetrics.swift'], '''
import Foundation
import CoreGraphics
func pixels(_ value: UInt8, width: Int = 2) -> CGImage {
    let bytes = Data((0 ..< width * 2).flatMap { _ in [value, value, value, 255] })
    return CGImage(width: width, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: CGDataProvider(data: bytes as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}
''' + comparison + '''
let exact = mediaLabThumbnailDifference(pixels(0), pixels(0))
precondition(exact["maximum_error"] as? Int == 0)
precondition(exact["mean_absolute_error"] as? Double == 0)
precondition(exact["ssim"] as? Double == 1)
let rounded = mediaLabThumbnailDifference(pixels(0), pixels(1))
precondition(rounded["maximum_error"] as? Int == 1)
precondition(abs((rounded["mean_absolute_error"] as! Double) - 0.75) < 0.001)
precondition(abs((rounded["psnr_db"] as! Double) - 10 * log10(255 * 255 / 0.75)) < 0.001)
precondition(abs((rounded["ssim"] as! Double) - 6.5025 / 7.5025) < 0.000001)
precondition(mediaLabThumbnailSSIM([], [], width: 0, height: 0).isNaN)
let partial = [UInt8](repeating: 100, count: 9 * 11 * 4)
precondition(mediaLabThumbnailSSIM(partial, partial, width: 9, height: 11) == 1)
precondition(mediaLabThumbnailSSIM(partial, Array(partial.dropLast()), width: 9, height: 11).isNaN)
precondition(mediaLabThumbnailDifference(pixels(0), pixels(0, width: 3))["width_matches"] as? Bool == false)
precondition(mediaLabThumbnailDifference(nil, pixels(0)).isEmpty)
print("canonical thumbnail error metrics passed")
''')
        self.assertIn('canonical thumbnail error metrics passed', output)

    def test_thumbnail_uses_a_descriptor_url_before_the_snapshot_fallback(self):
        source = (LAB.parent / 'MediaDecodeServer/MediaDecodeThumbnail.swift').read_text()
        render = source.split('    static func render(file:', 1)[1].split('    static func renderFirstFrame', 1)[0]
        program = r"""
import Foundation
import CoreGraphics
import CoreMedia
struct IOSurface {}
struct MediaDecodeThumbnailInput {
    let snapshot: Bool
    init?(file: FileHandle, snapshot: Bool = true, descriptorURL: Bool = false) { self.snapshot = descriptorURL || snapshot }
    func asset(fileExtension: String) -> Bool { snapshot }
}
final class AVAssetImageGenerator {
    var appliesPreferredTrackTransform = false
    var maximumSize = CGSize.zero
    init(asset: Bool) { precondition(asset, "Thumbnail still takes the slow custom resource-loader path") }
    func copyCGImage(at: CMTime, actualTime: UnsafeMutablePointer<CMTime>?) throws -> CGImage {
        CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }
}
enum Thumbnail {
    static func outputColorSpace(_ source: CGColorSpace?) -> CGColorSpace { CGColorSpaceCreateDeviceRGB() }
    static func surface(_ image: CGImage, colorSpace: CGColorSpace) -> IOSurface? { IOSurface() }
    static func renderFFmpeg(file: FileHandle, maximumSide: Int) -> IOSurface? { nil }
    static func render(file:""" + render + r"""
}
precondition(Thumbnail.render(file: FileHandle.standardInput, maximumSide: 800) != nil)
print("descriptor snapshot route passed")
"""
        self.assertIn('descriptor snapshot route passed', self.compile_and_run([], program))

    def test_payload_identity_preserves_poison_keys_without_formatting_overhead(self):
        source = (LAB.parent / 'MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        method = source.split('    static func digest(_ data:', 1)[1].split('    static func identity(', 1)[0]
        output = self.compile_and_run([], r"""
import Foundation
import CommonCrypto
func unchanged(_ data: Data) -> String {
    var result = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG($0.count), &result) }
    return result.map { String(format: "%02x", $0) }.joined()
}
enum Input {
    static func digest(_ data:""" + method + r"""
}
let inputs = [Data(), Data("abc".utf8), Data((0..<8192).map { UInt8($0 % 256) })]
for data in inputs { precondition(Input.digest(data) == unchanged(data)) }
func measure(_ digest: (Data) -> String) -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<200 {
        for data in inputs { precondition(digest(data).count == 64) }
    }
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 600_000
}
var baseline: [Double] = []
var actual: [Double] = []
for index in 0..<7 {
    if index % 2 == 0 { baseline.append(measure(unchanged)); actual.append(measure(Input.digest)) }
    else { actual.append(measure(Input.digest)); baseline.append(measure(unchanged)) }
}
baseline.sort(); actual.sort()
print("identity baseline_us=\(baseline[3]) actual_us=\(actual[3]) ratio=\(actual[3] / baseline[3])")
if actual[3] > baseline[3] * 0.5 { fputs("Payload identity still spends the decode budget formatting hex\n", stderr); exit(1) }
""")
        print(output.strip())
        self.assertIn('identity baseline_us=', output)

    def test_prewarm_prepares_shared_audio_storage_off_main_before_completion(self):
        source = (LAB.parent / 'MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        method = source.split('    public func prewarm(', 1)[1].split('    private func connect(', 1)[0]
        output = self.compile_and_run([], r"""
import Foundation
var allocations = 0
var pixelWarmups = 0
enum MediaDecodePixels {
    static func prewarm() {
        precondition(!Thread.isMainThread)
        pixelWarmups += 1
    }
}
struct IOSurface {}
enum MediaDecodeLimits {
    static let audioCapacity = 1024
    static func makeBytes(_ size: Int) -> IOSurface? {
        precondition(!Thread.isMainThread)
        allocations += 1
        return IOSurface()
    }
}
func MDRingSize(_ size: Int) -> Int { size }
final class Standby {
    var prepared = 0
    func prepare(timeout: TimeInterval, completion: @escaping (Bool) -> Void) {
        precondition(!Thread.isMainThread)
        prepared += 1
        completion(true)
    }
}
final class Client {
    let queue = DispatchQueue(label: "client")
    var reusableAudioRings: [IOSurface] = []
    var accepted = true
    var timeout = 10.0
    var standby: Standby? = Standby()
    func connect(_ completion: (Bool) -> Void) { completion(accepted) }
    public func prewarm(""" + method + r"""
}
let client = Client()
let done = DispatchSemaphore(value: 0)
client.prewarm { ready in
    precondition(ready && allocations == 1 && client.reusableAudioRings.count == 1 && pixelWarmups == 1 && client.standby?.prepared == 1)
    client.prewarm { ready in
        precondition(ready && allocations == 1 && pixelWarmups == 2 && client.standby?.prepared == 2)
        client.accepted = false
        client.reusableAudioRings.removeAll()
        client.prewarm { ready in
            precondition(!ready && allocations == 1 && client.reusableAudioRings.isEmpty && pixelWarmups == 2 && client.standby?.prepared == 2)
            done.signal()
        }
    }
}
precondition(done.wait(timeout: .now() + 5) == .success)
print("prewarm storage, reuse, and refusal passed")
""")
        self.assertIn('prewarm storage, reuse, and refusal passed', output)

    def test_mpeg4_comparator_does_not_force_an_unsupported_hardware_format(self):
        factory = next(line for line in (LAB / 'main.swift').read_text().splitlines() if 'let videoSource = audio ? nil :' in line)
        output = self.compile_and_run([], '''
import Foundation
struct SoftwareVideoSource {
    let hardware: Bool
    init(path: String, hintVP9: Bool, unpremultiplyAlpha: Bool, useHardwareAcceleration: Bool) { hardware = useHardwareAcceleration }
}
func hardware(path: String) -> Bool {
    let audio = false
''' + factory + '''
    return videoSource!.hardware
}
for (file, expected) in [("mpeg4.mp4", false), ("sticker.webm", false), ("h264.mp4", true), ("hevc.mp4", true), ("av1.mp4", true)] {
    precondition(hardware(path: "/fixtures/" + file) == expected, file)
}
print("five baseline hardware preferences passed")
''')
        self.assertIn('five baseline hardware preferences passed', output)

    def compile_and_run(self, sources, program):
        with tempfile.TemporaryDirectory(prefix="media-lab-regressions-") as directory:
            scratch = Path(directory)
            main = scratch / "main.swift"
            main.write_text(program)
            binary = scratch / "regressions"
            environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(scratch / "cache"), SWIFTPM_MODULECACHE_OVERRIDE=str(scratch / "cache"))
            compiled = subprocess.run(["xcrun", "swiftc", "-module-cache-path", str(scratch / "cache"), *map(str, sources), str(main), "-o", str(binary)], env=environment, capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            executed = subprocess.run([str(binary)], capture_output=True, text=True)
            self.assertEqual(executed.returncode, 0, executed.stdout + executed.stderr)
            return executed.stdout

    def test_scheduled_decode_prefetches_with_bounded_credits_while_sink_waits(self):
        with tempfile.TemporaryDirectory(prefix="media-scheduled-prefetch-") as directory:
            directory = Path(directory)
            sources = []
            for path in [LAB.parent / "MediaDecodeXPC/MediaDecodePrefetch.swift", LAB / "ScheduledSource.swift"]:
                copied = directory / path.name
                copied.write_text(path.read_text().replace("import MediaDecodeXPC\n", "") if path.exists() else "")
                sources.append(copied)
            output = self.compile_and_run(sources, r'''
import Foundation
import CoreMedia

public enum MediaDecodeError: Error { case busy, rejected, closed }
enum MediaLabFailure: Error { case message(String) }
var reads = 0
let queue = DispatchQueue(label: "fixture")
let complete = DispatchSemaphore(value: 0)
queue.async {
    let source = MediaLabScheduledSource<Int>(capacity: 4, read: { completion in
        reads += 1
        completion(.success(reads <= 10 ? reads : nil))
    })
    precondition(reads == 4)
    precondition(try! source.next() == 1)
    precondition(reads == 5, "Decoder must read ahead while renderer holds the first output")
    for expected in 2 ... 10 { precondition(try! source.next() == expected) }
    precondition(try! source.next() == nil)
    source.close()
    do { _ = try source.next(); preconditionFailure("Closed source returned output") }
    catch MediaDecodeError.closed {}
    catch { preconditionFailure("Unexpected error: \(error)") }
    complete.signal()
}
precondition(complete.wait(timeout: .now() + 5) == .success)
print("bounded scheduled read-ahead, EOF, and close passed")
''')
            self.assertIn("bounded scheduled read-ahead, EOF, and close passed", output)

    def test_recovery_records_crash_board_markers_without_relaxing_failure_gates(self):
        source = (LAB / 'Recovery.swift').read_text()
        self.assertIn('onDisconnect:', source)
        self.assertIn('report["disconnects"]', source)
        self.assertIn('catch MediaDecodeError.poisoned', source)

    def test_recovery_errors_identify_the_last_operation(self):
        source = (LAB / 'Recovery.swift').read_text()
        self.assertIn('report["stage"]', source)
        for stage in ['open healthy video', 'open healthy audio', 'open culprit', 'faulting read', 'healthy recovery']:
            self.assertIn(stage, source)

    def test_thumbnail_rejections_preserve_stream_error(self):
        self.assertIn('result.error = String(describing: error)', (LAB / 'Thumbnail.swift').read_text())

    def test_thumbnail_parity_compares_ffmpeg_to_unchanged_avfoundation(self):
        source = (LAB.parent / "MediaDecodeServer/MediaDecodeThumbnail.swift").read_text()
        self.assertIn("AVAssetImageGenerator", source)
        self.assertIn("copyCGImage", source)
        production = (ROOT / "packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift").read_text()
        self.assertNotIn("MediaDecodeClient.shared.thumbnail", production)
        self.assertIn("MediaDecodeClient.shared.firstFrame(input:", production)
        self.assertIn("mediaLabRequestThumbnail(client: client", (LAB / "Thumbnail.swift").read_text())

    def test_thumbnail_runs_production_thumbnail_and_pixel_renderer(self):
        helper = LAB / "Thumbnail.swift"
        source = helper.read_text().split("func mediaLabThumbnailDifference", 1)[0] if helper.exists() else (LAB / "main.swift").read_text().split("func thumbnail(", 1)[1].split("func runMediaLab", 1)[0]
        if not helper.exists():
            source = "func thumbnail(" + source
        with tempfile.TemporaryDirectory(prefix="media-thumbnail-path-") as directory:
            adapter = Path(directory) / "Thumbnail.swift"
            adapter.write_text("import Foundation\nimport CoreMedia\nimport CoreVideo\n" + source.replace("import MediaDecodeXPC\n", ""))
            output = self.compile_and_run([adapter], r'''
import Foundation
import CoreMedia
import CoreVideo

var calls: [String] = []
var returnFrame = true
var returnImage = true
var pixels: CVPixelBuffer?
precondition(CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &pixels) == kCVReturnSuccess)
let pixelBuffer = pixels!
enum MediaDecodeError: Error { case rejected }
enum MediaLabFailure: Error { case message(String) }
struct MediaDecodeInfo {}
struct MediaDecodeVideoFrame { let pixelBuffer: CVPixelBuffer }
enum MediaDecodeOutput { case video(MediaDecodeVideoFrame) }
final class MediaDecodeStream {
    let info = MediaDecodeInfo()
    func read(completion: (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) { calls.append("read"); completion(.success(returnFrame ? .video(MediaDecodeVideoFrame(pixelBuffer: pixelBuffer)) : nil)) }
    func close() { calls.append("close") }
}
final class MediaDecodeClient {
    func open(path: String, audio: Bool, completion: (Result<MediaDecodeStream, MediaDecodeError>) -> Void) { precondition(!audio); calls.append("open"); completion(.success(MediaDecodeStream())) }
    func thumbnail(path: String, maximumSide: Int, diagnostic: ((String) -> Void)? = nil, completion: (Result<CVPixelBuffer, MediaDecodeError>) -> Void) { calls.append("thumbnail"); completion(returnFrame ? .success(pixelBuffer) : .failure(.rejected)) }
}
enum MediaDecodeImages {
    static func image(_ frame: MediaDecodeVideoFrame, info: MediaDecodeInfo, maximumSize: CGSize) -> CGImage? {
        calls.append("render"); return returnImage ? fixtureImage : nil
    }
}
func mediaLabRequestThumbnail(client: MediaDecodeClient, path: String, completion: (CGImage?) -> Void) -> () -> Void {
    calls.append("firstFrame")
    completion(returnFrame && returnImage ? fixtureImage : nil)
    return { calls.append("cancel") }
}
let fixtureImage = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
func mediaLabLegacyThumbnail(path: String) throws -> CGImage { calls.append("baseline"); return fixtureImage }
func mediaLabRasterize(_ image: CGImage) throws -> CVPixelBuffer { calls.append("rasterize"); return pixelBuffer }
func mediaLabNow() -> Double { Double(calls.count + 1) }
final class MediaLabReply<T> {
    private var result: T?
    func finish(_ result: T) { self.result = result }
    func wait() throws -> T { result! }
}
final class MediaLabMeasurement {
    var thumbnailImage: CGImage?
    var total = 0.0
    var firstFrame = 0.0
    var steps: [Double] = []
    var eof = false
    var error: String?
    func appendVideo(_ buffer: CVPixelBuffer, pts: CMTime, duration: CMTime) {}
}
let isolated = thumbnail(client: MediaDecodeClient(), path: "fixture")
precondition(isolated.error == nil && isolated.eof)
precondition(calls == ["firstFrame", "cancel", "rasterize"], "Thumbnail path: \(calls)")
precondition(isolated.total == 2, "Only production thumbnail/render should be timed")
calls = []
let baseline = thumbnail(client: nil, path: "fixture")
precondition(baseline.error == nil && baseline.eof)
precondition(calls == ["baseline", "rasterize"])
precondition(baseline.total == 1)
for missingFrame in [true, false] {
    calls = []
    returnFrame = !missingFrame
    returnImage = false
    let failed = thumbnail(client: MediaDecodeClient(), path: "fixture")
    precondition(failed.error != nil && !failed.eof)
    precondition(calls == ["firstFrame", "cancel"])
}
print("production and unchanged thumbnail paths passed")
''')
            self.assertIn("production and unchanged thumbnail paths passed", output)

    def test_baseline_audio_rewinds_after_probe_before_reading(self):
        source = Path(__file__).with_name("baseline-support") / "MediaLabBeta.swift"
        with tempfile.TemporaryDirectory(prefix="media-baseline-regression-") as directory:
            adapter = Path(directory) / "Adapter.swift"
            adapter.write_text(source.read_text().replace("import FFMpegBinding\n", ""))
            output = self.compile_and_run([adapter], r'''
import Foundation
import CoreMedia

var calls: [String] = []
let FFMpegAVFormatStreamTypeAudio = 1
enum FFMpegMediaFrameSourceContextHelpers { static let registerFFMpegGlobals = true }
final class FFMpegAVFormatContext {
    func openInput(withDirectFilePath path: String) -> Bool { calls.append("open"); return true }
    func findStreamInfo() -> Bool { calls.append("probe"); return true }
    func streamIndices(for type: Int) -> [NSNumber] { [NSNumber(value: 2)] }
    func codecId(atStreamIndex index: Int32) -> Int { 1 }
    func codecParams(atStreamIndex index: Int32, to context: FFMpegAVCodecContext) -> Bool { true }
    func fpsAndTimebase(forStreamIndex index: Int32, defaultTimeBase: CMTime) -> (timebase: CMTime, fps: CMTime) { (CMTime(value: 1, timescale: 48000), CMTime(value: 960, timescale: 48000)) }
    func seekFrame(forStreamIndex index: Int32, pts: Int64, positionOnKeyframe: Bool) { calls.append("seek:\(index):\(pts):\(positionOnKeyframe)") }
    func readFrame(into packet: FFMpegPacket) -> Bool { calls.append("read"); return false }
}
final class FFMpegAVCodec {
    static func find(forId id: Int, preferHardwareAccelerationCapable: Bool) -> FFMpegAVCodec? { FFMpegAVCodec() }
}
final class FFMpegAVCodecContext {
    init(codec: FFMpegAVCodec) {}
    func open() -> Bool { true }
}
final class FFMpegPacket { var streamIndex: Int32 = 2; var pts: Int64 = 0; var dts: Int64 = 0; var duration: Int64 = 960 }
struct MediaTrackDecodableFrame {
    enum Kind { case audio }
    init(type: Kind, packet: FFMpegPacket, pts: CMTime, dts: CMTime, duration: CMTime) {}
}
struct FakeFrame { let sampleBuffer: CMSampleBuffer }
final class FFMpegAudioFrameDecoder {
    init(codecContext: FFMpegAVCodecContext) {}
    func takeQueuedFrame() -> FakeFrame? { nil }
    func takeRemainingFrame() -> FakeFrame? { nil }
    func send(frame: MediaTrackDecodableFrame) -> Bool { true }
    func decode() -> FakeFrame? { nil }
}
func ffmpegPacketDuration(_ value: Int64, timebase: CMTime) -> CMTime? { CMTime(value: value, timescale: timebase.timescale) }
let source = MediaLabBetaSource.audio(path: "fixture")
precondition(source.hasStream)
_ = source.readSampleBuffer()
guard calls == ["open", "probe", "seek:2:0:true", "read"] else {
    fputs("Probe must rewind before decode: \(calls)\n", stderr)
    exit(1)
}
print("baseline rewind passed")
''')
            self.assertIn("baseline rewind passed", output)

    def test_backpressure_retries_are_bounded_and_include_wait_time(self):
        output = self.compile_and_run([LAB / "Retry.swift"], r'''
import Foundation

enum Failure: Error { case busy, terminal, deadline }
var now = 0.0
var attempts = 0
var waits = 0
let value: Int = try mediaLabRetry(deadline: 10, now: { now }, wait: { waits += 1; now += 1 }, retryable: { if case Failure.busy = $0 { return true }; return false }, expired: { Failure.deadline }) {
    attempts += 1
    if attempts < 4 { throw Failure.busy }
    return 42
}
precondition(value == 42 && attempts == 4 && waits == 3 && now == 3)
attempts = 0
do {
    let _: Int = try mediaLabRetry(deadline: 5, now: { now }, wait: { waits += 1; now += 1 }, retryable: { if case Failure.busy = $0 { return true }; return false }, expired: { Failure.deadline }) { attempts += 1; throw Failure.busy }
    preconditionFailure("Permanent backpressure must expire")
} catch Failure.deadline { precondition(now == 5 && attempts == 3) }
attempts = 0
do {
    let _: Int = try mediaLabRetry(deadline: 10, now: { now }, wait: { waits += 1; now += 1 }, retryable: { if case Failure.busy = $0 { return true }; return false }, expired: { Failure.deadline }) { attempts += 1; throw Failure.terminal }
    preconditionFailure("Terminal errors must propagate")
} catch Failure.terminal { precondition(attempts == 1 && now == 5) }
print("three retry scenarios passed")
''')
        self.assertIn("three retry scenarios passed", output)


if __name__ == "__main__":
    unittest.main()
