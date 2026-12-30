import InputDataUI
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import ThemeSettings
import XCTest
@testable import FeatureScreensUI

final class WallpaperLibraryTests: OfflinePageTestCase {
    func testOnlyTheSameWallpaperFromAMessageIsSentAsThatMessage() throws {
        let server = ChannelAdminsPageTests.Server(), user = testUser(7, accessHash: .personal(1)), id = EngineMessage.Id(peerId: user.id, namespace: Namespaces.Message.Cloud, id: 67)
        server.captureMethod = -1879389471
        try open(server, peers: [user])
        _ = context.account.postbox.transaction {
            $0.addMessages([.init(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: user.id, text: "", attributes: [], media: [])], location: .UpperHistoryBlock)
        }.start()
        context.navigation._frameRect = CGRect(x: 0, y: 0, width: 400, height: 300)
        let settings = words(925826256, 1, 2), peer = words(-571955892, 7, 0, 1, 0), new = words(13) + peer + words(-1770371538, 0, 0) + settings
        for (source, color, request) in [(WallpaperSource.message(id), UInt32(2), words(14) + peer + settings + words(67)), (.message(id), 3, new), (.chat(EnginePeer(user)), 2, new)] {
            let page = try XCTUnwrap(WallpaperPreviewHost(LoomScreenArguments(account: context, native: ["wallpaper": Wallpaper.color(color), "source": source])))
            for action in try [XCTUnwrap(LoomActionRequest(.wallpaperPreviewSetColors, [[2], .null])), XCTUnwrap(LoomActionRequest(.wallpaperPreviewApply, [true]))] { page.perform(action, call: .init { _, _ in }) }
            try wait { !server.saved.with { $0 }.isEmpty }
            XCTAssertEqual(server.saved.swap([]), [request])
        }
    }

    func testWallpaperSourceBehavior() {
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 505), partialReference: nil, resource: LocalFileMediaResource(fileId: 505), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: 1024, attributes: [.ImageSize(size: PixelDimensions(width: 600, height: 600))], alternativeRepresentations: [])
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
