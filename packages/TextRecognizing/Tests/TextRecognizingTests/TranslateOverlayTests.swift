import XCTest
import AppKit
@testable import TextRecognizing

final class TranslateOverlayTests: XCTestCase {

    override func setUp() {
        super.setUp()
        _ = TestBootstrap.installed
    }

    private func detected(_ text: String, y: CGFloat) throws -> TextRecognizing.Result.Detected {
        func point(_ x: CGFloat, _ y: CGFloat) -> String { "{\"_x\":\"\(x)\",\"_y\":\"\(y)\"}" }
        let json = """
        {"text":"\(text)","_topLeft":\(point(0.1, y + 0.1)),"_topRight":\(point(0.6, y + 0.1)),
         "_bottomLeft":\(point(0.1, y)),"_bottomRight":\(point(0.6, y)),
         "_boundingBox":{"origin":\(point(0.1, y)),"size":{"_width":"0.5","_height":"0.1"}}}
        """
        return try JSONDecoder().decode(TextRecognizing.Result.Detected.self, from: Data(json.utf8))
    }

    private func image() -> CGImage {
        let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    func testTranslationWithFewerBlocksThanRecognizedText() throws {
        let blocks = [try detected("Hello", y: 0.7), try detected("World", y: 0.4)]
        let result = TextRecognizing.Result.finish(image: image(), text: blocks, barcodes: [])
        let selector = TextRecognizing.ImageTextSelector(frame: NSMakeRect(0, 0, 400, 300))
        selector.set(result, translate: .progress(result))
        selector.set(result, translate: .success(translated: [.init(text: "Hallo", detected: blocks[0])], original: result))
        selector.set(result, translate: .success(translated: blocks.map { .init(text: $0.text + "!", detected: $0) }, original: result))
        let single = TextRecognizing.Result.finish(image: image(), text: [blocks[0]], barcodes: [])
        selector.set(single, translate: .success(translated: [.init(text: "Hallo", detected: blocks[0])], original: single))
    }
}
