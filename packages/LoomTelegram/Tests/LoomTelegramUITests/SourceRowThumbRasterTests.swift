import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class SourceRowThumbRasterTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private final class Source: LoomImageSource {
        let opts: Bool
        var loads = 0
        let orange: CGImage

        init(opts: Bool) {
            self.opts = opts
            let ctx = CGContext(data: nil, width: 30, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra)!
            ctx.setFillColor(CGColor(colorSpace: LoomRasterSpace.sRGB, components: [1, 149 / 255, 0, 1])!)
            ctx.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
            orange = ctx.makeImage()!
        }

        func handles(_ name: String) -> Bool { name.hasPrefix("src:") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loads += 1
            update(orange, false)
            return nil
        }

        func drawsRowThumbInWindowSpace(_ name: String) -> Bool { opts }
    }

    private let source = """
    Screen { Card { Row(id: "a") { Image("src:a").frame(width: 30, height: 30).mask("thumb"); RowTitle(text: "A") }; Row(id: "b") { Image("src:b").frame(width: 30, height: 30); RowTitle(text: "B") } }; Image("src:c").frame(width: 30, height: 30).mask("thumb") }
    """

    private func makeView(_ images: Source, space: NSColorSpace) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 400, height: 300), images: images)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.colorSpace = space
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func images(_ view: LoomView) -> [CGImage?] {
        var found: [CGImage?] = []
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .image, let l = e.renderObject as? ImageLayer else { return }
            found.append(l.contents.map { $0 as! CGImage })
        }
        return found
    }

    func testAnOptedInSourceThumbInARowIsDeepInTheWindowSpaceAndGroupsTheRow() throws {
        let view = try makeView(Source(opts: true), space: .displayP3)
        let shown = images(view)
        XCTAssertEqual(shown.count, 3)
        XCTAssertEqual(shown[0]?.bitsPerComponent, 16)
        XCTAssertEqual(shown[0]?.colorSpace?.name, CGColorSpace.displayP3)
        for plain in shown[1...] {
            XCTAssertEqual(plain?.bitsPerComponent, 8, "outside a row, or without mask(\"thumb\"), the image is untouched")
        }
        var row: LoomLayer?
        view.runtime.root.forEachDescendant { e in if row == nil, e.style.mask == LoomRasterSpace.group { row = e.renderObject as? LoomLayer } }
        XCTAssertTrue(row?.mask is LoomGroupMask)
    }

    func testWithoutTheOptInSourceImagesStayAsDelivered() throws {
        let images = Source(opts: false)
        let view = try makeView(images, space: .displayP3)
        for image in self.images(view) {
            XCTAssertTrue(image === images.orange)
        }
    }

    func testAnSRGBWindowNeverConverts() throws {
        let images = Source(opts: true)
        let view = try makeView(images, space: .sRGB)
        for image in self.images(view) {
            XCTAssertTrue(image === images.orange)
        }
    }

    func testAColourSpaceChangeReloadsTheThumbInTheNewSpace() throws {
        let images = Source(opts: true)
        let view = try makeView(images, space: .sRGB)
        XCTAssertTrue(self.images(view)[0] === images.orange)
        let before = images.loads
        view.window?.colorSpace = .displayP3
        view.viewDidChangeBackingProperties()
        view.updateNow()
        XCTAssertGreaterThan(images.loads, before)
        XCTAssertEqual(self.images(view)[0]?.colorSpace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(self.images(view)[0]?.bitsPerComponent, 16)
    }
}
