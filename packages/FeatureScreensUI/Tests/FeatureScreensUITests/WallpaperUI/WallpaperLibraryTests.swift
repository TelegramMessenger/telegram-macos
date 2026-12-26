import Postbox
import TelegramCore
import TelegramTheme
import ThemeSettings
import XCTest
@testable import FeatureScreensUI

final class WallpaperLibraryTests: XCTestCase {
    override func setUp() { super.setUp(); FeatureScreensTestTheme.install() }

    func testWallpaperSourceBehavior() {
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 505), partialReference: nil, resource: LocalFileMediaResource(fileId: 505), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: 1024, attributes: [.ImageSize(size: PixelDimensions(width: 600, height: 600))], alternativeRepresentations: [])
        let original = TelegramWallpaper.file(.init(id: 50, accessHash: 2, isCreator: false, isDefault: false, isPattern: true, isDark: false, slug: "s1", file: file, settings: WallpaperSettings(colors: [0x111111])))
        let updated = Wallpaper.file(slug: "s1", file: file, settings: WallpaperSettings(colors: [0x222222], intensity: 70), isPattern: true, gift: nil)
        let source = WallpaperSource.gallery(original)
        XCTAssertTrue(source.keepsImageAspect)
        if case let .file(installed)? = source.cloudWallpaperToInstall(updated) {
            XCTAssertTrue(installed.slug == "s1" && installed.settings.colors == [0x222222] && installed.settings.intensity == 70)
        } else { XCTFail("Expected file wallpaper") }
        XCTAssertFalse(WallpaperSource.custom(nil).keepsImageAspect)
        XCTAssertNil(WallpaperSource.custom(original).cloudWallpaperToInstall(updated))
    }
}
