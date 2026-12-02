import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class DrawnCornersTests: XCTestCase {
    private func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel[3]
    }

    func testDrawnCornersPutABitmapInTheLayerAndAPlainBoxKeepsCoreAnimationCorners() throws {
        let doc = try LoomCompiler.compile("ZStack(alignment: .topLeading) { Rect().background(.accent).cornerRadius(2, curve: \"drawn\").frame(width: 40, height: 6).animation(duration: 0.2) Rect().background(.accent).cornerRadius(2).frame(width: 40, height: 6).offset(y: 20).animation(duration: 0.2) }", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        var rects: [Element] = []
        view.runtime.root.forEachDescendant { e in if e.kind == .rect { rects.append(e) } }
        XCTAssertEqual(rects.count, 2)
        let drawn = try XCTUnwrap(rects.first { $0.style.offsetY == 0 })
        let plain = try XCTUnwrap(rects.first { $0.style.offsetY != 0 })
        let d = try XCTUnwrap(drawn.renderObject as? LoomLayer)
        let p = try XCTUnwrap(plain.renderObject as? LoomLayer)
        XCTAssertNotNil(d.contents)
        XCTAssertNil(d.backgroundColor)
        XCTAssertEqual(d.cornerRadius, 0)
        XCTAssertEqual(d.contentsGravity, .left)
        XCTAssertTrue(d.masksToBounds)
        let image = d.contents as! CGImage
        XCTAssertEqual(image.width, Int(40 * d.contentsScale) + 2)
        XCTAssertNil(p.contents)
        XCTAssertNotNil(p.backgroundColor)
        XCTAssertEqual(p.cornerRadius, 2)
        XCTAssertFalse(Flattener.isFlattenable(drawn))
    }

    func testBottomOnlyRadiiRoundTheBottomCornersOfTheImage() throws {
        let radii = try XCTUnwrap(LoomCornerRadii(.record(["topLeading": .int(0), "topTrailing": .int(0), "bottomLeading": .int(20), "bottomTrailing": .int(20), "curve": .string("drawn")]), fallback: 0))
        let box = LoomDrawnBox(color: NSColor.black.cgColor, radii: radii, size: CGSize(width: 100, height: 60), scale: 2, space: LoomRasterSpace.sRGB)
        let image = try XCTUnwrap(box.draw())
        let top = 1, bottom = image.height - 2, left = 1, right = image.width - 2
        XCTAssertEqual(alpha(image, x: left, y: top), 255)
        XCTAssertEqual(alpha(image, x: right, y: top), 255)
        XCTAssertEqual(alpha(image, x: left, y: bottom), 0)
        XCTAssertEqual(alpha(image, x: right, y: bottom), 0)
    }
}
