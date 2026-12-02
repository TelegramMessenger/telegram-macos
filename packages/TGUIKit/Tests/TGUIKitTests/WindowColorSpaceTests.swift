import Cocoa
import XCTest
@testable import TGUIKit
@testable import LoomAppKit
@testable import LoomNative

final class WindowColorSpaceTests: XCTestCase {
    private let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    override func tearDown() {
        setDisplayColorSpace(nil)
        setDisplayColorSpace(nil, target: .viewer)
        super.tearDown()
    }

    private func image(space: CGColorSpace) -> CGImage {
        let context = CGContext(data: nil, width: 16, height: 12, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 12))
        return context.makeImage()!
    }

    func testWindowsAndDrawingUseSRGBByDefault() {
        XCTAssertTrue(WindowColorSpace.usesSRGB)
        XCTAssertTrue(CFEqual(deviceColorSpace, srgb))
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        XCTAssertEqual(window.colorSpace, .sRGB)
        XCTAssertFalse(window.canRepresent(.p3))
        let generated = generateImage(CGSize(width: 10, height: 10), rotatedContext: { size, context in
            context.setFillColor(NSColor.red.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
        })
        XCTAssertTrue(CFEqual(generated!.colorSpace!, srgb))
    }

    func testDisplayImageInSRGBWindowNeedsNoConversion() {
        setDisplayColorSpace(srgb)
        XCTAssertNil(currentDisplayColorSpace())
        let generated = generateDisplayImage(CGSize(width: 10, height: 10), contextGenerator: { size, context in
            context.setFillColor(NSColor.red.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
        }, scale: 1)
        XCTAssertTrue(CFEqual(generated!.colorSpace!, srgb))
    }

    func testDeviceImagesAreRetaggedWithoutCopying() {
        let source = image(space: CGColorSpaceCreateDeviceRGB())
        let display = makeDisplayImage(source)
        XCTAssertTrue(CFEqual(display.colorSpace!, srgb))
        XCTAssertTrue(display.dataProvider === source.dataProvider)
        let other = image(space: p3)
        XCTAssertTrue(makeDisplayImage(other) === other)
    }

    func testViewerTargetConvertsSeparatelyFromWindows() {
        setDisplayColorSpace(srgb)
        setDisplayColorSpace(p3, target: .viewer)
        XCTAssertNil(currentDisplayColorSpace())
        XCTAssertTrue(CFEqual(currentDisplayColorSpace(.viewer)!, p3))
        let draw: (CGSize, CGContext) -> Void = { size, context in
            context.setFillColor(CGColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
        }
        let viewer = generateDisplayImage(CGSize(width: 8, height: 8), contextGenerator: draw, scale: 1, target: .viewer)!
        let window = generateDisplayImage(CGSize(width: 8, height: 8), contextGenerator: draw, scale: 1)!
        XCTAssertTrue(CFEqual(viewer.colorSpace!, p3))
        XCTAssertTrue(CFEqual(window.colorSpace!, srgb))
    }
}
