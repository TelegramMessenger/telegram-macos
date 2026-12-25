import Foundation
import LoomCore
import MediaDecodeXPC
import PlatformServices
import XCTest
@testable import ImageCanvasUI
@testable import MediaDecodeServer

final class EditImageCanvasWebmTests: XCTestCase {
    private var previous: PlatformServicing?

    override func setUp() {
        let helpers = HeadlessIsolatedHelpers(), core = MediaDecodeHelperCore()
        helpers.handle(IsolatedHelper.mediaDecode.name) { request, answer in
            DispatchQueue.global(qos: .userInitiated).async {
                switch core.answer(request, isCancelled: { false }) {
                case let .success(message): answer(.message(message))
                case let .failure(code): answer(.failure(code))
                }
            }
        }
        previous = Platform.current
        Platform.install(Platform.headless(isolatedHelpers: helpers))
    }

    override func tearDown() {
        if let previous { Platform.install(previous) }
    }

    private func frames(_ path: String, _ indexes: [Int]) -> (count: Int, images: [LoomPixelImage?])? {
        var result: (count: Int, images: [LoomPixelImage?])?
        let done = expectation(description: "read")
        DispatchQueue.global(qos: .userInitiated).async {
            if let source = EditImageCanvasStickerFrameSource(animation: .init(kind: .webm, path: path), size: CGSize(width: 512, height: 512)) {
                result = (source.frameCount, indexes.map(source.image(at:)))
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return result
    }

    func testEveryFrameHasItsPictureAndRewindingRepeatsIt() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("packages/Loom/Devkit/media/fixtures/sample.webm").path
        let order = Array(0 ..< 30) + [0, 17, 5, 29, 30]
        let read = try XCTUnwrap(frames(path, order))
        XCTAssertEqual(read.count, 30)
        let pixels = try zip(order, read.images).map { index, image -> Data in
            let image = try XCTUnwrap(image, "\(index)")
            XCTAssertEqual([image.width, image.height], [64, 48])
            return try XCTUnwrap(PlatformImage(image).pixels, "\(index)").premultipliedRGBA
        }
        XCTAssertEqual(stride(from: 6, to: 30, by: 6).map { pixels[$0] == pixels[$0 - 6] }, [false, false, true, false])
        for index in 0 ..< 30 { XCTAssertEqual(pixels[index], pixels[index / 6 * 6], "\(index)") }
        for (offset, index) in order.enumerated().dropFirst(30) { XCTAssertEqual(pixels[offset], pixels[index % 30], "\(index)") }
        XCTAssertTrue(pixels[0].indices.contains { $0 % 4 == 3 && pixels[0][$0] < 255 })
    }

    func testBrokenAndMissingFilesAreRefused() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".webm")
        XCTAssertNil(frames(url.path, []))
        try Data("not a video".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(frames(url.path, []))
    }
}
