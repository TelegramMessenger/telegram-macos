import Foundation
import LoomApp; import LoomCore
import LoomUI
import TelegramUtils
import XCTest

final class LoomLayeredImageSourceTests: XCTestCase {
    func testEveryAnswerFromBelowComesThrough() {
        let below = Below(), layer = Layer(fallback: below)
        XCTAssertTrue(layer.handles("below") && layer.handles("own:a"))
        XCTAssertTrue(layer.appliesTransforms("below") && layer.drawsRowThumbInWindowSpace("below"))
        XCTAssertEqual(layer.contentIdentity("below"), "same")
        XCTAssertEqual(layer.imageSize("below", scale: 2), CGSize(width: 7, height: 9))
        XCTAssertTrue(layer.hasReadyImage("below", size: CGSize(), scale: 2, options: LoomImageOptions()))
        _ = layer.thumbnailImage("below", size: CGSize(), scale: 2)
        _ = layer.inlineMedia("5", size: CGSize(), tint: LoomColor.white)
        _ = layer.loadImage("below", size: CGSize(), scale: 2) { _, _ in }
        _ = layer.loadImage("below", size: CGSize(), scale: 2, options: LoomImageOptions(blur: 3)) { _, _ in }
        XCTAssertEqual(below.asked, ["thumbnail below", "media 5", "plain below", "blur 3.0 below"])
    }

    func testOwnNamesNeverReachTheSourceBelow() {
        let below = Below(), layer = Layer(fallback: below)
        XCTAssertFalse(layer.appliesTransforms("own:a") || layer.drawsRowThumbInWindowSpace("own:a"))
        XCTAssertFalse(layer.hasReadyImage("own:a", size: CGSize(), scale: 2, options: LoomImageOptions()))
        XCTAssertEqual(layer.contentIdentity("own:a"), "own:a")
        XCTAssertNil(layer.thumbnailImage("own:a", size: CGSize(), scale: 2))
        XCTAssertNil(layer.imageSize("own:a", scale: 2))
        _ = layer.loadImage("own:a", size: CGSize(), scale: 2, options: LoomImageOptions(blur: 3)) { _, _ in }
        XCTAssertEqual(layer.loaded, ["own:a 0.0", "own:a 3.0"])
        XCTAssertEqual(below.asked, [])
    }

    func testOptionsOnlyGoToASourceThatAppliesThem() {
        let below = Below()
        below.transforms = false
        _ = Layer(fallback: below).loadImage("below", size: CGSize(), scale: 2, options: LoomImageOptions(blur: 3)) { _, _ in }
        XCTAssertEqual(below.asked, ["plain below"])
        XCTAssertFalse(Layer(fallback: nil).handles("below"))
        XCTAssertEqual(Layer(fallback: nil).contentIdentity("below"), "below")
    }
}

private final class Layer: LoomLayeredImageSource {
    let fallback: LoomImageSource?
    private(set) var loaded: [String] = []
    init(fallback: LoomImageSource?) { self.fallback = fallback }
    func owns(_ name: String) -> Bool { name.hasPrefix("own:") }
    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        loaded.append("\(name) \(options.blur)")
        return nil
    }
}

private final class Below: LoomImageSource {
    var transforms = true
    private(set) var asked: [String] = []
    func handles(_ name: String) -> Bool { name == "below" }
    func appliesTransforms(_ name: String) -> Bool { transforms }
    func drawsRowThumbInWindowSpace(_ name: String) -> Bool { true }
    func contentIdentity(_ name: String) -> String { "same" }
    func imageSize(_ name: String, scale: CGFloat) -> CGSize? { CGSize(width: 7, height: 9) }
    func hasReadyImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions) -> Bool { true }
    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? { asked.append("media \(id)"); return nil }
    func thumbnailImage(_ name: String, size: CGSize, scale: CGFloat) -> LoomPixelImage? { asked.append("thumbnail \(name)"); return nil }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        asked.append("plain \(name)")
        return nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        asked.append("blur \(options.blur) \(name)")
        return nil
    }
}
