import Foundation
import LoomApp; import LoomCore
@testable import LoomPlugins
import LoomUI
import PlatformServices
import XCTest

final class PluginImageAdmissionTests: XCTestCase {
    func testWarmPluginImageDeliveryAvoidsDecoderAndRetainsPixelBudget() throws {
        guard LoomPlatform.supportsUntrustedContent else { throw XCTSkip("Plugins require macOS 10.15") }
        let previous = LoomPluginImageDecoding.isolatedDecode
        defer { LoomPluginImageDecoding.isolatedDecode = previous }
        let side = LoomPluginLimits.assetImagePixelDimension
        XCTAssertEqual(side * side, LoomPluginLimits.imagePixelsPerView)
        let image = try XCTUnwrap(PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(count: side * side * 4))).flatMap(LoomPluginImages.native))
        let pngHeader = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        var requests = 0
        var reply: ((LoomPixelImage?) -> Void)?
        LoomPluginImageDecoding.isolatedDecode = { bytes, kind, completion in
            XCTAssertEqual(bytes, pngHeader)
            XCTAssertEqual(kind, .png)
            requests += 1
            reply = completion
            return LoomImageRequest {}
        }
        let source = LoomPluginImages(files: ["assets/a.png": pngHeader, "assets/b.png": pngHeader])
        var result: LoomPixelImage?
        let request = source.loadImage("a.png", size: CGSize(width: 24, height: 24), scale: 1) { result = $0; XCTAssertFalse($1) }
        XCTAssertNotNil(request)
        XCTAssertNil(result)
        reply?(image)
        XCTAssertTrue(result === image)
        result = nil
        XCTAssertNil(source.loadImage("a.png", size: .zero, scale: 1) { result = $0; XCTAssertFalse($1) })
        XCTAssertTrue(result === image)
        XCTAssertNil(source.loadImage("b.png", size: .zero, scale: 1) { XCTAssertNil($0); XCTAssertFalse($1) })
        XCTAssertEqual(requests, 1)
    }

    func testThePhotoOfAPeerReplacesItsPreview() throws {
        guard LoomPlatform.supportsUntrustedContent else { throw XCTSkip("Plugins require macOS 10.15") }
        let side = LoomPluginLimits.hostImagePixelDimension, fits = LoomPluginLimits.imagePixelsPerView / (side * side), provider = PluginTestImages()
        let images = try (0 ..< 2).map { _ in try XCTUnwrap(LoomPictureDrawing(size: CGSize(width: side, height: side)).image()) }
        let source = LoomPluginImages(files: [:], hostProvider: provider, canSeePeer: { _ in true }, allows: { _ in true })
        var shown: LoomPixelImage?
        func load(_ peer: Int) -> Bool { source.loadImage("peer:0:\(peer)", size: CGSize(width: side, height: side), scale: 1) { image, _ in shown = image } != nil }

        XCTAssertTrue(load(1))
        provider.requests.last?.update(images[0])
        provider.requests.last?.update(nil)
        provider.requests.last?.completion()
        shown = nil
        XCTAssertTrue(load(1))
        XCTAssertTrue(shown === images[0])
        XCTAssertNotNil(source.imageSize("peer:0:1", scale: 1))
        provider.requests.last?.update(images[1])
        provider.requests.last?.completion()
        XCTAssertTrue(shown === images[1])
        provider.requests.first?.update(images[0])
        XCTAssertTrue(shown === images[1])
        XCTAssertFalse(load(1))
        for peer in 2 ... fits + 1 {
            XCTAssertTrue(load(peer))
            provider.requests.last?.update(images[0])
            XCTAssertEqual(shown != nil, peer <= fits, "\(peer) of \(fits)")
        }
    }
}
