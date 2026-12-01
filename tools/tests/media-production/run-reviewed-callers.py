from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/GalleryUI/Sources/GalleryUI/MGalleryVideoItem.swift').read_text()
if 'isolatedMediaThumbnail' in source:
    subprocess.run(['python3', str(root / 'tools/tests/media-thumbnails/run-gallery.py')], check=True)
    raise SystemExit(0)
if 'MediaDecodeClient.shared.metadata' not in source:
    from beta_scope import verify_beta
    verify_beta('packages/GalleryUI/Sources/GalleryUI/MGalleryVideoItem.swift')
    raise SystemExit(0)
body = source.split('    private var examinatedSize: CGSize?', 1)[1].split('    public override var notFittedSize', 1)[0]
if 'dimensionDisposable' not in body:
    body = '    private let dimensionDisposable = MetaDisposable()\n' + body
program = '''import XCTest
import AppKit
import AVFoundation
import SwiftSignalKit
struct Dimensions { let size: CGSize }
struct Media { var dimensions: Dimensions?; let resource: String }
let downloads = ValuePromise<Bool>(false)
struct ResourceData { let path: String; let complete: Bool }
struct MediaBox {
    func resourceStoragePath(_ resource: String) -> String { resource }
    func resourceData(_ resource: String) -> Signal<ResourceData, NoError> {
        downloads.get() |> map { ResourceData(path: resource, complete: $0) }
    }
}
enum MediaBoxContent { static var protected = true; static func isProtected(path: String) -> Bool { protected } }
struct Metadata { let displaySize: CGSize }
enum DecodeError: Error { case poisoned, interrupted, unavailable, busy, rejected }
final class MediaDecodeClient {
    static let shared = MediaDecodeClient()
    var replies: [(Result<Metadata, DecodeError>) -> Void] = []
    func metadata(path: String, completion: @escaping (Result<Metadata, DecodeError>) -> Void) { replies.append(completion) }
}
struct Postbox { let mediaBox = MediaBox() }
struct Account { let postbox = Postbox() }
struct Context { let account = Account() }
struct Track { let naturalSize: CGSize; let preferredTransform: CGAffineTransform }
struct Asset { let track: Track?; func tracks(withMediaType: AVMediaType) -> [Track] { track.map { [$0] } ?? [] } }
var decryptedTrack: Track?
var openedPaths: [String] = []
func mediaBoxAsset(path: String, pathExtension: String) -> Asset { openedPaths.append(path); return Asset(track: decryptedTrack) }
final class Item {
    let context = Context()
    let size = Promise<NSSize>()
    var sizeValue: NSSize { dimensions ?? CGSize(width: 300, height: 300) }
    var media: Media
    init(path: String, dimensions: CGSize? = nil) { media = Media(dimensions: dimensions.map { Dimensions(size: $0) }, resource: path) }
    deinit { dimensionDisposable.dispose() }
    private var examinatedSize: CGSize?
''' + body + '''
}
final class ProtectedGalleryTests: XCTestCase {
    var path: String!
    override func setUpWithError() throws {
        path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try Data("ciphertext".utf8).write(to: URL(fileURLWithPath: path))
        openedPaths = []
        MediaBoxContent.protected = true
        MediaDecodeClient.shared.replies = []
        downloads.set(false)
        decryptedTrack = Track(naturalSize: CGSize(width: 1920, height: 1080), preferredTransform: CGAffineTransform(rotationAngle: .pi / 2))
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: path) }
    func testUnprotectedDocumentNeverInvokesTheHostAssetParser() {
        MediaBoxContent.protected = false
        downloads.set(true)
        let item = Item(path: path)
        XCTAssertNil(item.dimensions)
        XCTAssertTrue(openedPaths.isEmpty)
        XCTAssertEqual(MediaDecodeClient.shared.replies.count, 1)
        XCTAssertNil(item.dimensions)
        XCTAssertEqual(MediaDecodeClient.shared.replies.count, 1)
        let done = expectation(description: "metadata layout")
        let observation = item.size.get().start(next: { size in
            XCTAssertEqual(size, CGSize(width: 1080, height: 1920))
            done.fulfill()
        })
        MediaDecodeClient.shared.replies.first?(.success(Metadata(displaySize: CGSize(width: 1080, height: 1920))))
        wait(for: [done], timeout: 1)
        observation.dispose()
        XCTAssertEqual(item.dimensions, CGSize(width: 1080, height: 1920))
    }
    func testUnprotectedDownloadWaitsAndPoisonRemainsAPlaceholder() {
        MediaBoxContent.protected = false
        let item = Item(path: path)
        XCTAssertNil(item.dimensions)
        XCTAssertTrue(MediaDecodeClient.shared.replies.isEmpty)
        downloads.set(true)
        XCTAssertEqual(MediaDecodeClient.shared.replies.count, 1)
        MediaDecodeClient.shared.replies.first?(.failure(.poisoned))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        XCTAssertNil(item.dimensions)
        XCTAssertEqual(MediaDecodeClient.shared.replies.count, 1)
        XCTAssertTrue(openedPaths.isEmpty)
    }
    func testTransientMetadataFailureReopensAndRecoversDimensions() {
        MediaBoxContent.protected = false
        downloads.set(true)
        let item = Item(path: path)
        XCTAssertNil(item.dimensions)
        MediaDecodeClient.shared.replies.first?(.failure(.interrupted))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        XCTAssertEqual(MediaDecodeClient.shared.replies.count, 2)
        let recovered = expectation(description: "metadata recovered")
        let observation = item.size.get().start(next: { _ in recovered.fulfill() })
        if MediaDecodeClient.shared.replies.count == 2 { MediaDecodeClient.shared.replies[1](.success(Metadata(displaySize: CGSize(width: 640, height: 480)))) }
        wait(for: [recovered], timeout: 1)
        XCTAssertTrue(openedPaths.isEmpty)
        observation.dispose()
    }
    func testMetadataRetriesRemainBoundedAndDoNotRetainTheItem() {
        MediaBoxContent.protected = false
        downloads.set(true)
        var item: Item? = Item(path: path)
        weak var weakItem = item
        XCTAssertNil(item?.dimensions)
        for index in 0 ..< 4 {
            if MediaDecodeClient.shared.replies.count > index { MediaDecodeClient.shared.replies[index](.failure(.unavailable)) }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
        }
        XCTAssertEqual(MediaDecodeClient.shared.replies.count, 4)
        XCTAssertNil(item?.dimensions)
        item = nil
        XCTAssertNil(weakItem)
    }
    func testReleaseCancelsPendingDownloadAndIgnoresLateMetadata() {
        MediaBoxContent.protected = false
        var item: Item? = Item(path: path)
        weak var released = item
        XCTAssertNil(item?.dimensions)
        item = nil
        XCTAssertNil(released)
        downloads.set(true)
        XCTAssertTrue(MediaDecodeClient.shared.replies.isEmpty)
    }
    func testProtectedDocumentWithoutDimensionsUsesTheDecryptionAwareAsset() {
        let item = Item(path: path)
        XCTAssertEqual(item.dimensions!.width, 1080, accuracy: 0.001)
        XCTAssertEqual(item.dimensions!.height, 1920, accuracy: 0.001)
        XCTAssertEqual(openedPaths, [path])
    }
    func testServerDimensionsAvoidOpeningTheAsset() {
        let item = Item(path: path, dimensions: CGSize(width: 640, height: 480))
        XCTAssertEqual(item.dimensions, CGSize(width: 640, height: 480))
        XCTAssertTrue(openedPaths.isEmpty)
    }
    func testUnavailableTrackCanBeDiscoveredOnTheNextAccess() {
        let track = decryptedTrack
        decryptedTrack = nil
        let item = Item(path: path)
        XCTAssertNil(item.dimensions)
        decryptedTrack = track
        XCTAssertNotNil(item.dimensions)
        XCTAssertEqual(openedPaths.count, 2)
    }
    func testMissingFileCanBeDiscoveredAfterDownload() throws {
        try FileManager.default.removeItem(atPath: path)
        let item = Item(path: path)
        XCTAssertNil(item.dimensions)
        XCTAssertTrue(openedPaths.isEmpty)
        try Data("ciphertext".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertNotNil(item.dimensions)
    }
}
'''
with tempfile.TemporaryDirectory(prefix='media-protected-gallery-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "ProtectedGallery", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "' + str(root / 'submodules/telegram-ios/submodules/SSignalKit') + '")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests/Tests.swift').write_text(program)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-p1-clang', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-p1-clang')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=environment).returncode)
