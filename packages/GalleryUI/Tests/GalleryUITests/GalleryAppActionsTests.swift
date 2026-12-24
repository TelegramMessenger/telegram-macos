import XCTest
import AppAnalytics
import ChatModeTypes
import Postbox
import PlatformServices
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
@testable import GalleryUI

final class GalleryAppActionsTests: XCTestCase {
    func testGalleryAppActionsRegisterByTypedKey() {
        func check<Input, Output>(_ action: AppAction<Input, Output>, _ name: String, returning result: Output) {
            XCTAssertEqual(action.name, name)
            AppActions.register(action) { _, _ in result }
            XCTAssertTrue(AppActions.isRegistered(action))
            AppActions.unregister(action)
        }
        check(AppAction<(String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Void>.galleryOpenAdUrl, "gallery.openAdUrl", returning: ())
        check(AppAction<(PeerId, Bool, MessageId?, ChatInitialAction?), Void>.galleryOpenInfo, "gallery.openInfo", returning: ())
        check(AppAction<(Message, [Message]?, PlatformWindow, AnalyticsContext), Void>.galleryShowShare, "gallery.showShare", returning: ())
        check(AppAction<PlatformWindow, Void>.galleryShowAdAbout, "gallery.showAdAbout", returning: ())
        check(AppAction<(String?, String, String, PlatformWindow), Void>.galleryShowTranslate, "gallery.showTranslate", returning: ())
        check(AppAction<Message, Bool>.galleryCanSendHere, "gallery.canSendHere", returning: false)
        check(AppAction<String, Void>.gallerySendHere, "gallery.sendHere", returning: ())
        check(AppAction<PeerId, Void>.galleryOpenSharedMedia, "gallery.openSharedMedia", returning: ())
        check(AppAction<Void, Void>.galleryOpenDownloadSearch, "gallery.openDownloadSearch", returning: ())
        check(AppAction<(String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, (Bool) -> Void), Void>.galleryOpenRecognizedLink, "gallery.openRecognizedLink", returning: ())
        check(AppAction<Message, ((String) -> Void)?>.galleryStickerSender, "gallery.stickerSender", returning: nil)
    }
}
