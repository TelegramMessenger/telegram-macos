import XCTest
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
@testable import ImageCanvasUI

final class ImageCanvasLoomScreensTests: XCTestCase {
    private let screenIds = [
        "media.video_editor",
        "media.video_crop",
        "media.video_tools",
        "imagecanvas.editcontrols",
    ]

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
            XCTAssertFalse(entry.requiresAccount, id)
            XCTAssertNotNil(entry.makeConfiguration, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testEditControlsRequiresNativeArguments() {
        ImageCanvasLoomScreens.register()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        XCTAssertNil(LoomScreens.controller("imagecanvas.editcontrols", environment: environment))
    }

    func testStandaloneEditorAsksForBlurredBackdrop() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        func meta(alone: Bool) -> [String: Value] {
            EditImageCanvasLoomLibrary.make(
                image: image,
                actions: [],
                entities: [],
                context: nil,
                updatedImage: { _, _ in },
                closeHandler: {},
                options: EditImageCanvasOptions(alone: alone),
                initialToolSettings: (EditImageCanvasToolSettings.defaults(), .pen),
                persistToolSettings: false,
                fixedViewportSize: NSMakeSize(720, 600)
            ).meta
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
