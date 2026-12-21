import AppKit
import ImageDecodeServer
import ImageDecodeXPC
import XCTest
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
@testable import ImageCanvasUI

final class ImageCanvasLoomScreensTests: XCTestCase {
    private let screenIds = ["imagecanvas.cutout", "avatar.editimage", "media.image_canvas", "media.video_editor", "media.video_crop", "media.video_tools"]
    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.imageCanvasMakeStickerPicker)
        super.tearDown()
    }

    func testRegisterPopulatesImageCanvasScreensWithBundledDocuments() throws {
        ImageCanvasLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertEqual(entry.requiresAccount, id == "avatar.editimage" || id == "imagecanvas.cutout", id)
            XCTAssertNotNil(entry.makeConfiguration, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    private func surface(_ image: CGImage, _ data: EditedImageData) throws -> ImageCanvasHost {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ImageCanvasHost(environment, account: nil, image: image, data: data, settings: .plain))
        host.view.setFrameSize(CGSize(width: 400, height: 400))
        return host
    }

    func testCropCanvasRestoresSavedSelectionOnFirstLayout() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), selectedRect: CGRect(x: 40, y: 50, width: 120, height: 90))
        let host = try surface(image, data)
        XCTAssertEqual(["w", "h", "rx", "ry", "rw", "rh"].map { host.view.runtime.value(of: $0)?.asInt }, [392, 262, 40, 50, 120, 90])
    }

    func testCanvasRasterizesRotationAndCropWithTransparentPixels() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.clear(CGRect(x: 0, y: 0, width: 40, height: 20))
        ctx.setFillColor(NSColor.red.cgColor)
        ctx.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
        let edit = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), orientation: .right)
        let page = try XCTUnwrap(edit.canvasPage(XCTUnwrap(ctx.makeImage()), crop: CGRect(x: 4, y: 5, width: 12, height: 30), overlays: true, paint: true))
        let output = try XCTUnwrap(ImageDecodeEngine.decode(page))
        let image = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2)?.image)
        XCTAssertEqual([image.width, image.height], [12, 30])
        let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(pixels[3], 255)
        XCTAssertEqual(pixels[29 * image.bytesPerRow + 3], 0)
    }

    func testCropCanvasShowsThePhotoAndTracksItemDrags() throws {
        func bitmap(_ width: Int, _ height: Int) throws -> CGImage {
            try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        }
        let pasted = try bitmap(20, 20)
        let stableId = AnyHashable(Int64(7))
        var data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), selectedRect: .zero)
        data.images = [.init(url: URL(fileURLWithPath: "/pasted"), img: NSImage(cgImage: pasted, size: NSSize(width: 20, height: 20)), stableId: stableId, rect: NSRect(x: 30, y: 40, width: 50, height: 60), rotation: 0)]
        data.selectedImage = stableId
        let canvas = try surface(bitmap(600, 400), data)
        let photo = try XCTUnwrap(canvas.view.element(id: "photo"))
        XCTAssertEqual(canvas.view.rect(of: photo), CGRect(x: 4, y: 69, width: 392, height: 262))
        func bitmaps(_ layer: CALayer?) -> Int {
            guard let layer else { return 0 }
            let own = CFGetTypeID(layer.contents as CFTypeRef) == CGImage.typeID ? 1 : 0
            return own + (layer.sublayers ?? []).reduce(0) { $0 + bitmaps($1) }
        }
        XCTAssertGreaterThanOrEqual(bitmaps(canvas.view.layer), 2)
        let item = try XCTUnwrap(canvas.view.element(id: "item-7"))
        XCTAssertEqual(canvas.view.rect(of: item), CGRect(x: 34, y: 109, width: 50, height: 60))
        XCTAssertNotNil(canvas.view.element(id: "item-7-br"))
        _ = canvas.view.runtime.handle("itemMovePress", [.string("7"), .bool(true)])
        _ = canvas.view.runtime.handle("itemMoveDrag", [.string("7"), .double(5), .double(-3)])
        _ = canvas.view.runtime.handle("pickItem", [.string("7"), .bool(false)])
        canvas.view.updateNow()
        XCTAssertEqual(canvas.view.rect(of: try XCTUnwrap(canvas.view.element(id: "item-7"))).origin, CGPoint(x: 39, y: 106))
        canvas.view.runtime.set("hidden", .bool(true))
        canvas.view.updateNow()
        XCTAssertNil(canvas.view.element(id: "photo"))
    }

    func testStandaloneEditorAsksForBlurredBackdrop() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        func meta(alone: Bool) -> [String: Value] {
            EditImageCanvasLoomLibrary.make(image: image, actions: [], entities: [], context: nil, updatedImage: { _, _ in }, closeHandler: {},
                options: .init(alone: alone), initialToolSettings: (EditImageCanvasToolSettings.defaults(), .pen), persistToolSettings: false, fixedViewportSize: NSMakeSize(720, 600)).configuration.meta
        }
        XCTAssertEqual(meta(alone: true)["backdrop"]?.asString, "blur")
        XCTAssertNil(meta(alone: false)["backdrop"])
    }

    func testImageCanvasAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Bool, EditImageCanvasStickerPicker?>.imageCanvasMakeStickerPicker.name, "imageCanvas.makeStickerPicker")
        XCTAssertFalse(AppActions.isRegistered(.imageCanvasMakeStickerPicker))
        AppActions.register(.imageCanvasMakeStickerPicker) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.imageCanvasMakeStickerPicker))
        AppActions.unregister(.imageCanvasMakeStickerPicker)
        XCTAssertFalse(AppActions.isRegistered(.imageCanvasMakeStickerPicker))
    }
}
