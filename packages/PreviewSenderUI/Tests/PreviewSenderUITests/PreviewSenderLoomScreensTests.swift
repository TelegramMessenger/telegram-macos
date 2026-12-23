import Foundation
import XCTest
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaImages
import LottiePlayer
import TelegramTheme
@testable import PreviewSenderUI

final class PreviewSenderLoomScreensTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.previewSenderMakeEmojies)
        super.tearDown()
    }

    func testPreviewSenderAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<TelegramPresentationTheme, PreviewSenderEmojies?>.previewSenderMakeEmojies.name, "previewSender.makeEmojies")
        AppActions.register(.previewSenderMakeEmojies) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.previewSenderMakeEmojies))
    }

    func testCanCollagesAllowsSilentVideoOrGifInMediaAlbumWhenInCollageOmitsAnimated() {
        let attrs: (String, String, Bool, Bool) -> [TelegramMediaFileAttribute] = { mime, _, isMedia, inCollage in
            guard isMedia, mime.hasPrefix("video") else { return [] }
            var attrs: [TelegramMediaFileAttribute] = [
                .Video(duration: 2, size: PixelDimensions(width: 320, height: 240), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil)
            ]
            if !inCollage {
                attrs.append(.Animated)
            }
            return attrs
        }
        let photo = URL(fileURLWithPath: "/tmp/photo.jpg")
        let mp4Gif = URL(fileURLWithPath: "/tmp/clip.mp4")
        let gif = URL(fileURLWithPath: "/tmp/anim.gif")
        XCTAssertTrue(canCollagesFromUrl([mp4Gif, photo], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([photo, mp4Gif], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([gif, photo], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([photo, gif], fileAttributes: attrs))
    }
}
