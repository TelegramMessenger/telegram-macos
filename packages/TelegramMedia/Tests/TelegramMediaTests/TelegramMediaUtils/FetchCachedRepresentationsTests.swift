import CoreGraphics
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaImages
import TelegramMediaResources
import XCTest
@testable import TelegramMedia

final class FetchCachedRepresentationsTests: XCTestCase {
    private func makeTestImage() -> CGImage {
        makeSolidCGImage(width: 4, height: 4, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    func testDecodeStickerScaledDataAndLottieSizeGuard() throws {
        let frame = makeTestImage(); var webp = 0, isolated = 0, fallback = 0
        let result = decodeNonCompressedAnimatedSticker(Data([0x52, 0x49, 0x46, 0x46]), decodeWebPFrame: { _ in webp += 1; return frame }, decodeIsolatedWebP: { _ in isolated += 1; return frame }, decodeFallback: { _ in fallback += 1; return frame })
        XCTAssertTrue(result === frame); XCTAssertEqual([webp, isolated, fallback], [1, 0, 0])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scaled-\(UUID().uuidString)")
        try Data([0xff, 0xd8, 0xff]).write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(scaledImageRepresentationSourceData(MediaResourceData(path: url.path, offset: 0, size: 3, complete: false)))
        XCTAssertEqual(scaledImageRepresentationSourceData(MediaResourceData(path: url.path, offset: 0, size: 3, complete: true)), Data([0xff, 0xd8, 0xff]))

        var factoryCalls = 0
        MediaRenderHooks.install(MediaRenderHooks(themePreview: { _, _, _ in fatalError() }, drawBackground: { _, _, _, _, _ in }, topicIcon: { _, _, _, _ in fatalError() }, makeLottieRendererFromData: { _, _, _ in factoryCalls += 1; return nil }))
        XCTAssertNil(makeLottieImage(from: Data([1]), key: "zero", size: .zero, scale: 2))
        XCTAssertNil(makeLottieImage(from: Data([1]), key: "neg-scale", size: NSMakeSize(32, 32), scale: 0))
        XCTAssertEqual(factoryCalls, 0)
    }

    func testFetchMovMediaResourceErrorsWhenPendingRenderEndsEarly() {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("mov-early-\(UUID().uuidString).mp4").path
        var completeRender: (() -> Void)?
        let rendering = Signal<PendingVideoRenderEvent, NoError> { s in completeRender = { s.putCompletion() }; return EmptyDisposable }
        PendingVideoRenders.shared.add(path: path, info: PendingVideoRenderInfo(duration: 1, dimensions: NSSize(width: 100, height: 100), hasAudio: false, frame: { nil }), rendering: rendering)
        defer { PendingVideoRenders.shared.cancel(path: path) }
        let failed = expectation(description: "early error")
        let d = fetchMovMediaResource(resource: LocalFileVideoMediaResource(randomId: 12345, path: path)).start(error: { _ in failed.fulfill() })
        defer { d.dispose() }
        completeRender?(); wait(for: [failed], timeout: 1.5)
    }

    func testWriteCachedImageAndVideoRenderUploadState() throws {
        let image = makeTestImage(), okURL = FileManager.default.temporaryDirectory.appendingPathComponent("write-ok-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: okURL) }
        XCTAssertTrue(writeCachedImage(image, to: okURL, type: kUTTypePNG, quality: 0.4))
        XCTAssertTrue(FileManager.default.fileExists(atPath: okURL.path))
        let badURL = FileManager.default.temporaryDirectory.appendingPathComponent("missing-dir-\(UUID().uuidString)/out.png")
        XCTAssertFalse(writeCachedImage(image, to: badURL, type: kUTTypePNG, quality: 0.4))
        XCTAssertFalse(FileManager.default.fileExists(atPath: badURL.path))

        let path = try XCTUnwrap(writeCachedImageFile(image, type: kUTTypeJPEG, quality: 0.5, properties: nil))
        defer { try? FileManager.default.removeItem(atPath: path) }
        XCTAssertTrue(path.hasPrefix(NSTemporaryDirectory()) && FileManager.default.fileExists(atPath: path))
        XCTAssertNil(writeCachedImageFile(image, directory: NSTemporaryDirectory() + "missing-\(UUID().uuidString)/", type: kUTTypePNG, quality: 0.4))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString).mp4"), totalSize = 1_500_000
        let bytes = Data((0 ..< totalSize).map { UInt8(($0 &* 31) & 0xff) })
        try bytes.write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        var state = VideoRenderUploadState(minimumSize: 64 * 1024), assembled = Data(count: totalSize), header: Data?, completedSize: Int64?
        try state.update(.progress(path: url.path, size: Int64(totalSize - 10_000), headerSize: 32 * 1024), finalPath: url.path) {
            if case let .data(offset, data) = $0 { assembled.replaceSubrange(Int(offset) ..< (Int(offset) + data.count), with: data) }
        }
        try state.update(.completed(true), finalPath: url.path) {
            switch $0 {
            case let .data(offset, data): assembled.replaceSubrange(Int(offset) ..< (Int(offset) + data.count), with: data)
            case let .header(h): header = h
            case let .complete(s): completedSize = s
            case .completeFile: XCTFail("unexpected completeFile after streaming")
            }
        }
        XCTAssertEqual(assembled, bytes); XCTAssertEqual(header, bytes.prefix(32 * 1024)); XCTAssertEqual(completedSize, Int64(totalSize))
    }
}
