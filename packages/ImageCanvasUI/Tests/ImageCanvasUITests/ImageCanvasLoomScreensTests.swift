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

    private func cameraPhoto(_ width: Int, _ height: Int, space: CFString = CGColorSpace.sRGB) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: space))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func fill(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ rect: CGRect) throws {
            context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [red, green, blue, 1])))
            context.fill(rect)
        }
        let half = CGFloat(min(width, height)) / 2
        let (x, y) = (CGFloat(width) / 2, CGFloat(height) / 2)
        try fill(1, 1, 0, CGRect(x: 0, y: 0, width: width, height: height))
        try fill(0.8, 0.2, 0.1, CGRect(x: x - half, y: y, width: half, height: half))
        try fill(0.1, 0.7, 0.2, CGRect(x: x, y: y, width: half, height: half))
        try fill(0.1, 0.2, 0.8, CGRect(x: x - half, y: y - half, width: half, height: half))
        try fill(0.9, 0.9, 0.9, CGRect(x: x, y: y - half, width: half, height: half))
        return try XCTUnwrap(context.makeImage())
    }

    private func cameraPixels(_ image: CGImage, columns: Int, rows: Int) throws -> [String] {
        let bitmap = NSBitmapImageRep(cgImage: image)
        return try (0 ..< rows).map { row in
            try (0 ..< columns).map { column in
                let color = try XCTUnwrap(bitmap.colorAt(x: (2 * column + 1) * image.width / (2 * columns), y: (2 * row + 1) * image.height / (2 * rows)))
                let bright = [color.redComponent, color.greenComponent, color.blueComponent].map { $0 * color.alphaComponent > 0.45 }
                return [[false, false, false]: ".", [true, false, false]: "R", [false, true, false]: "G", [false, false, true]: "B", [true, true, true]: "W"][bright] ?? "?"
            }.joined()
        }
    }

    private func cameraBounds(_ image: CGImage) -> CGRect {
        let bitmap = NSBitmapImageRep(cgImage: image)
        var bounds = CGRect.null
        for y in 0 ..< image.height {
            for x in 0 ..< image.width {
                guard let color = bitmap.colorAt(x: x, y: y), max(color.redComponent, color.greenComponent, color.blueComponent) * color.alphaComponent > 0.35 else { continue }
                bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return bounds
    }

    private func cameraInset(_ photo: CGImage, frame: CGRect = CGRect(x: 0, y: 0, width: 60, height: 60)) -> EditImageCanvasEntity? {
        .cameraInset(photo, frame: frame, referenceSize: CGSize(width: 135, height: 240))
    }

    func testCameraInsetKeepsTheMiddleOfPortraitAndLandscapePhotosInACircle() throws {
        let golden = ["...RRGG...", ".RRRRGGGG.", ".RRRRGGGG.", "RRRRRGGGGG", "RRRRRGGGGG", "BBBBBWWWWW", "BBBBBWWWWW", ".BBBBWWWW.", ".BBBBWWWW.", "...BBWW..."]
        for (width, height, side) in [(90, 160, 90), (160, 90, 90), (90, 90, 90), (1200, 1620, 1080), (1620, 1200, 1080)] {
            for space in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
                let name = "\(width)x\(height) \(space)"
                let image = try XCTUnwrap(cameraInset(cameraPhoto(width, height, space: space))?.sticker?.image)
                XCTAssertEqual([image.width, image.height, image.bitsPerComponent], [side, side, 8], name)
                XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB, name)
                XCTAssertEqual(try cameraPixels(image, columns: 10, rows: 10), golden, name)
                let bitmap = NSBitmapImageRep(cgImage: image)
                let source = try XCTUnwrap(CGColor(colorSpace: XCTUnwrap(CGColorSpace(name: space)), components: [0.8, 0.2, 0.1, 1])?
                    .converted(to: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), intent: .defaultIntent, options: nil)?.components)
                let color = try XCTUnwrap(bitmap.colorAt(x: side / 4, y: side / 4))
                for (value, expected) in zip([color.redComponent, color.greenComponent, color.blueComponent], source) {
                    XCTAssertEqual(value, min(1, max(0, expected)), accuracy: 2 / 255, name)
                }
                let radius = Double(side) / 2
                for y in stride(from: 0, to: side, by: max(1, side / 90)) {
                    let edge = radius - (radius * radius - pow(Double(y) + 0.5 - radius, 2)).squareRoot()
                    for (x, alpha) in [(Int(edge) - 2, 0), (Int(edge) + 2, 1), (side - Int(edge) + 1, 0), (side - Int(edge) - 3, 1)] where (0 ..< side).contains(x) && abs(Double(y) - radius) < radius * 0.7 {
                        XCTAssertEqual(bitmap.colorAt(x: x, y: y)?.alphaComponent, CGFloat(alpha), "\(name) \(x), \(y)")
                    }
                }
            }
        }
    }

    func testCameraInsetAcceptsTinyPhotosAndRejectsEmptyFrames() throws {
        for (width, height, side) in [(1, 1, 1), (1, 7, 1), (5, 2, 2)] {
            XCTAssertEqual(try cameraInset(cameraPhoto(width, height))?.sticker?.image.width, side)
        }
        let entity = try XCTUnwrap(cameraInset(cameraPhoto(8, 6), frame: CGRect(x: 20, y: 30, width: 40, height: 50)))
        XCTAssertEqual(entity.position, CGPoint(x: 40, y: 55))
        XCTAssertEqual(entity.sticker?.baseSize, CGSize(width: 40, height: 50))
        XCTAssertEqual(entity.sticker?.isCameraInset, true)
        XCTAssertNil(try cameraInset(cameraPhoto(8, 6), frame: CGRect(x: 0, y: 0, width: 0, height: 50)))
        XCTAssertNil(try cameraInset(cameraPhoto(8, 6), frame: CGRect(x: 0, y: 0, width: 40, height: 0)))
    }

    private func restoredDraft(_ entity: EditImageCanvasEntity) throws -> [EditImageCanvasEntity] {
        let service = ImageDecodeService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let (previous, endpoint) = (ImageDecodeClient.shared, listener.endpoint)
        ImageDecodeClient.install(ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) })
        defer {
            ImageDecodeClient.install(previous)
            service.invalidateAll()
            listener.invalidate()
        }
        let data = try EditImageCanvasArchive.encode(paintings: [], entities: [entity])
        let decoded = expectation(description: "decoded")
        var draft: [EditImageCanvasEntity]?
        DispatchQueue.global().async {
            draft = try? EditImageCanvasArchive.decode(data).entities
            decoded.fulfill()
        }
        wait(for: [decoded], timeout: 15)
        return try XCTUnwrap(draft)
    }

    func testRestoredCameraDraftLooksTheSameInPreviewAndExport() throws {
        let turned = [".....", ".....", ".....", "..RG.", "..BG.", "..BW.", ".....", ".....", "....."]
        let flipped = [".....", ".....", ".....", "..GR.", "..WB.", "..WB.", ".....", ".....", "....."]
        for (width, height, rotation, golden) in [(90, 160, 0.3, turned), (160, 90, 0.3, turned), (90, 160, 0, flipped), (160, 90, 0, flipped)] {
            var entity = try XCTUnwrap(cameraInset(cameraPhoto(width, height), frame: CGRect(x: 50, y: 88, width: 60, height: 60)))
            (entity.rotation, entity.scale, entity.mirrored) = (rotation, 1.25, rotation == 0)
            let draft = try restoredDraft(entity)
            let restored = try XCTUnwrap(draft.first)
            XCTAssertEqual([restored.position.x, restored.position.y, restored.rotation, restored.scale], [80, 118, rotation, 1.25])
            XCTAssertEqual(restored.mirrored, rotation == 0)
            for scale in [1, 2] {
                let size = CGSize(width: 135 * scale, height: 240 * scale)
                let black = try XCTUnwrap(CGContext(data: nil, width: 135, height: 240, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
                let media = EditImageCanvasMedia(photo: black)
                let surface = try XCTUnwrap(media.makeSurface(size: CGSize(width: 135, height: 240), scale: CGFloat(scale), sampling: false))
                media.update(EditImageCanvasState(tool: .pen, tools: [:], touches: [], entities: draft))
                let preview = try XCTUnwrap(LoomLayerSnapshot.image(of: surface))
                let export = try XCTUnwrap(EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), entities: draft).videoPaintOverlay(size: size))
                XCTAssertEqual([preview.width, preview.height], [export.width, export.height])
                for image in [preview, export] {
                    XCTAssertEqual(try cameraPixels(image, columns: 5, rows: 9), golden)
                }
                let (shown, saved) = (cameraBounds(preview), cameraBounds(export))
                let circle = CGRect(x: 42.5, y: 80.5, width: 75, height: 75).applying(CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
                for (left, right, expected) in [(shown.minX, saved.minX, circle.minX), (shown.minY, saved.minY, circle.minY), (shown.maxX, saved.maxX, circle.maxX), (shown.maxY, saved.maxY, circle.maxY)] {
                    XCTAssertEqual(left, right, accuracy: 1)
                    XCTAssertEqual(right, expected, accuracy: 1)
                }
            }
        }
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
