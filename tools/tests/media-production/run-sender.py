import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
path = 'packages/ChatHistoryModel/Sources/ChatHistoryModel/SenderController.swift'
current = (root / path).read_text()
beta = subprocess.check_output(['git', '-C', str(root), 'show', '8c4109ea0:' + path], text=True)
def method(source):
    return source[source.index('    public static func fileAttributes('):source.index('    public static func forwardMessages(')]
collage = (root / 'packages/PreviewSenderUI/Sources/PreviewSenderUI/CanCollage.swift').read_text()
collage = collage[collage.index('public func canCollagesFromUrl'):]
support = '''import XCTest
import AppKit
import AVFoundation
struct PixelDimensions: Equatable { let width: Int; let height: Int; init(_ size: CGSize) { width = Int(size.width); height = Int(size.height) } }
extension CGImage { var size: CGSize { CGSize(width: width, height: height) } }
extension CGSize { var pixel: PixelDimensions { PixelDimensions(self) } }
extension String { var nsstring: NSString { self as NSString }; var isDirectory: Bool { false } }
enum Flag: Hashable { case supportsStreaming }
enum TelegramMediaFileAttribute: Equatable {
    case Audio(isVoice: Bool, duration: Int, title: String?, performer: String?, waveform: Data?)
    case Video(duration: Double, size: PixelDimensions, flags: Set<Flag>, preloadSize: Int?, coverTime: Double?, videoCodec: String?)
    case FileName(fileName: String), Animated, hintFileIsLarge, ImageSize(size: PixelDimensions), Sticker(displayText: String, packReference: Int?, maskData: Data?)
}
struct Metadata { var duration = 2.5; var title: String? = "Title"; var performer: String? = "Artist"; var hasVideo = true; var hasAudio = true; var displaySize = CGSize(width: 640, height: 360) }
var metadata = Metadata()
enum MediaDecodeBackground { static func metadata(path: String) -> Metadata? { TestsMetadata.value } }
enum TestsMetadata { static var value: Metadata? = Metadata() }
final class Track { var naturalSize: CGSize { metadata.displaySize }; let preferredTransform = CGAffineTransform.identity }
final class AVURLAsset { init(url: URL) {}; var duration: CMTime { CMTime(seconds: metadata.duration, preferredTimescale: 600) }; func tracks(withMediaType type: AVMediaType) -> [Track] { (type == .audio ? metadata.hasAudio : metadata.hasVideo) ? [Track()] : [] } }
func audioTags(_ asset: AVURLAsset) -> [String: String] { ["title": metadata.title ?? "", "performer": metadata.performer ?? ""] }
struct Pending { let duration: Double; let dimensions: CGSize; let hasAudio: Bool }
final class PendingVideoRenders { static let shared = PendingVideoRenders(); var value: Pending?; func info(for path: String) -> Pending? { value } }
func MIMEType(_ path: String) -> String { path.hasSuffix("mp3") ? "audio/mpeg" : path.hasSuffix("webp") ? "image/webp" : "video/mp4" }
final class CollageHooks {
    static let shared = CollageHooks()
    func fileAttributes(_ mime: String, _ path: String, _ isMedia: Bool, _ inCollage: Bool) -> [TelegramMediaFileAttribute] { Sender.fileAttributes(for: mime, path: path, isMedia: isMedia, inCollage: inCollage) }
}
final class EditedPhotoVideos { static let shared = EditedPhotoVideos(); func contains(path: String) -> Bool { false } }
enum TGGifConverter { static func gifDimensionSize(_ path: String) -> CGSize { CGSize(width: 10, height: 10) } }
func convertFromWebP(_ data: Data) -> NSImage? { nil }
func fileSize(_ path: String) -> Int32? { 1024 }
'''
with tempfile.TemporaryDirectory(prefix='media-sender-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "SenderMedia", platforms: [.macOS(.v10_13)], targets: [.testTarget(name: "Tests", path: "Tests")])\n')
    tests = '''
final class SenderMediaTests: XCTestCase {
    override func setUp() { metadata = Metadata(); TestsMetadata.value = metadata; PendingVideoRenders.shared.value = nil }
    func compare(_ mime: String, media: Bool = true, collage: Bool = false) {
        TestsMetadata.value = metadata
        XCTAssertEqual(Sender.fileAttributes(for: mime, path: "/received/file.mp4", isMedia: media, inCollage: collage), Legacy.fileAttributes(for: mime, path: "/received/file.mp4", isMedia: media, inCollage: collage))
    }
    func testTwoFreshVideosStartAsACollageInSlowMode() {
        TestsMetadata.value = nil
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertTrue(canCollagesFromUrl([URL(fileURLWithPath: "/fresh/a.mp4"), URL(fileURLWithPath: "/fresh/b.mp4")]))
    }
    func testKnownSilentVideoStillPreventsGrouping() {
        metadata.hasAudio = false; TestsMetadata.value = metadata
        XCTAssertFalse(canCollagesFromUrl([URL(fileURLWithPath: "/silent/a.mp4"), URL(fileURLWithPath: "/silent/b.mp4")]))
    }
    func testMixedAudioAndVideoStillPreventsGrouping() {
        XCTAssertFalse(canCollagesFromUrl([URL(fileURLWithPath: "/music.mp3"), URL(fileURLWithPath: "/video.mp4")]))
    }
    func testVideoAudioAndDimensionsMatchBeta() { compare("video/mp4") }
    func testSilentVideoAnimationMatchesBeta() { metadata.hasAudio = false; compare("video/mp4") }
    func testCollageFlagsMatchBeta() { metadata.hasAudio = false; compare("video/mp4", collage: true) }
    func testNonMP4LargeFileHintMatchesBeta() { compare("video/quicktime") }
    func testAudioTagsAndDurationMatchBeta() { compare("audio/mpeg") }
    func testMissingAudioTagsStayEmpty() { metadata.title = nil; metadata.performer = nil; compare("audio/mp4") }
    func testPendingRenderDoesNotWaitForHelperMetadata() { PendingVideoRenders.shared.value = Pending(duration: 3, dimensions: CGSize(width: 320, height: 240), hasAudio: false); compare("video/mp4") }
    func testMissingVideoMatchesBetaFallback() { metadata.hasVideo = false; TestsMetadata.value = nil; XCTAssertEqual(Sender.fileAttributes(for: "video/mp4", path: "/received/file.mp4", isMedia: true), [.FileName(fileName: "file.mp4")]) }
    func testColdMainThreadCollageCheckDoesNotInventAnimation() { TestsMetadata.value = nil; XCTAssertTrue(Thread.isMainThread); XCTAssertFalse(Sender.fileAttributes(for: "video/mp4", path: "/received/file.mp4", isMedia: true, inCollage: true).contains(.Animated)) }
}
'''
    (directory / 'Tests/Tests.swift').write_text(support + '\nclass Sender {\n' + method(current) + '\n}\nclass Legacy {\n' + method(beta) + '\n}\n' + collage + tests)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=environment).returncode)
