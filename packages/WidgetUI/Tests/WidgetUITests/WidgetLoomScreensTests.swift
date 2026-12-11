import XCTest
import ColorPalette
import InputDataUI
import LoomCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import WidgetUI

final class WidgetLoomScreensTests: XCTestCase {
    override func tearDown() {
        LoomScreenRegistry.unregister("widget.hiddenspace")
        AppActions.unregister(.widgetDownloadAndApplyCloudTheme)
        AppActions.unregister(.widgetShowStickerPackPreview)
        AppActions.unregister(.widgetOpenAppearance)
        AppActions.unregister(.widgetOpenQuickSwitcher)
        AppActions.unregister(.widgetThemeAppearanceThumb)
        super.tearDown()
    }

    func testRegisterPopulatesWidgetScreensWithBundledDocuments() throws {
        WidgetLoomScreens.register()
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("widget.hiddenspace"))
        XCTAssertEqual(entry.id, "widget.hiddenspace")
        XCTAssertEqual(entry.access, .app)
        guard case let .bundled(bundledId, bundle) = entry.source else {
            XCTFail("widget.hiddenspace must be bundled")
            return
        }
        XCTAssertEqual(bundledId, "widget.hiddenspace")
        XCTAssertNotNil(bundle.url(forResource: "widget.hiddenspace", withExtension: "loomb", subdirectory: "Loom"))
    }

    func testWidgetAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(TelegramTheme, ColorPalette?, Bool), Signal<Never, Void>>.widgetDownloadAndApplyCloudTheme.name, "widget.downloadAndApplyCloudTheme")
        XCTAssertEqual(AppAction<(String, () -> Void), Void>.widgetShowStickerPackPreview.name, "widget.showStickerPackPreview")
        XCTAssertEqual(AppAction<Void, Void>.widgetOpenAppearance.name, "widget.openAppearance")
        XCTAssertEqual(AppAction<Void, Void>.widgetOpenQuickSwitcher.name, "widget.openQuickSwitcher")
        XCTAssertEqual(AppAction<(Bool, ColorPalette, ThemeSource), Signal<TransformImageResult, NoError>>.widgetThemeAppearanceThumb.name, "widget.themeAppearanceThumb")
        AppActions.register(.widgetDownloadAndApplyCloudTheme) { _, _ in .complete() }
        AppActions.register(.widgetShowStickerPackPreview) { _, _ in }
        AppActions.register(.widgetOpenAppearance) { _, _ in }
        AppActions.register(.widgetOpenQuickSwitcher) { _, _ in }
        AppActions.register(.widgetThemeAppearanceThumb) { _, _ in .complete() }
        XCTAssertTrue(AppActions.isRegistered(.widgetDownloadAndApplyCloudTheme))
        XCTAssertTrue(AppActions.isRegistered(.widgetShowStickerPackPreview))
        XCTAssertTrue(AppActions.isRegistered(.widgetOpenAppearance))
        XCTAssertTrue(AppActions.isRegistered(.widgetOpenQuickSwitcher))
        XCTAssertTrue(AppActions.isRegistered(.widgetThemeAppearanceThumb))
        AppActions.unregister(.widgetDownloadAndApplyCloudTheme)
        AppActions.unregister(.widgetShowStickerPackPreview)
        AppActions.unregister(.widgetOpenAppearance)
        AppActions.unregister(.widgetOpenQuickSwitcher)
        AppActions.unregister(.widgetThemeAppearanceThumb)
        XCTAssertFalse(AppActions.isRegistered(.widgetDownloadAndApplyCloudTheme))
        XCTAssertFalse(AppActions.isRegistered(.widgetShowStickerPackPreview))
        XCTAssertFalse(AppActions.isRegistered(.widgetOpenAppearance))
        XCTAssertFalse(AppActions.isRegistered(.widgetOpenQuickSwitcher))
        XCTAssertFalse(AppActions.isRegistered(.widgetThemeAppearanceThumb))
    }
}
