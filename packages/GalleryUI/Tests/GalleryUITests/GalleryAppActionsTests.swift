import Cocoa
import XCTest
import AppAnalytics
import ChatModeTypes
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
@testable import GalleryUI

final class GalleryAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.galleryOpenAdUrl)
        AppActions.unregister(.galleryOpenInfo)
        AppActions.unregister(.galleryShowShare)
        AppActions.unregister(.galleryMakeCaption)
        AppActions.unregister(.galleryMakeAdMessageText)
        AppActions.unregister(.galleryShowAdAbout)
        AppActions.unregister(.galleryShowTranslate)
        AppActions.unregister(.galleryCanSendHere)
        AppActions.unregister(.gallerySendHere)
        AppActions.unregister(.galleryOpenSharedMedia)
        AppActions.unregister(.galleryOpenDownloadSearch)
        AppActions.unregister(.galleryOpenRecognizedLink)
        AppActions.unregister(.galleryStickerSender)
        super.tearDown()
    }

    func testGalleryAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Void>.galleryOpenAdUrl.name, "gallery.openAdUrl")
        XCTAssertEqual(AppAction<(PeerId, Bool, MessageId?, ChatInitialAction?), Void>.galleryOpenInfo.name, "gallery.openInfo")
        XCTAssertEqual(AppAction<(Message, [Message]?, Window, AnalyticsContext), Void>.galleryShowShare.name, "gallery.showShare")
        XCTAssertEqual(AppAction<(Message, [MessageTextEntity], String, () -> Void), NSAttributedString>.galleryMakeCaption.name, "gallery.makeCaption")
        XCTAssertEqual(AppAction<Message, NSAttributedString>.galleryMakeAdMessageText.name, "gallery.makeAdMessageText")
        XCTAssertEqual(AppAction<Window, Void>.galleryShowAdAbout.name, "gallery.showAdAbout")
        XCTAssertEqual(AppAction<(String?, String, String, Window), Void>.galleryShowTranslate.name, "gallery.showTranslate")
        XCTAssertEqual(AppAction<Message, Bool>.galleryCanSendHere.name, "gallery.canSendHere")
        XCTAssertEqual(AppAction<String, Void>.gallerySendHere.name, "gallery.sendHere")
        XCTAssertEqual(AppAction<PeerId, Void>.galleryOpenSharedMedia.name, "gallery.openSharedMedia")
        XCTAssertEqual(AppAction<Void, Void>.galleryOpenDownloadSearch.name, "gallery.openDownloadSearch")
        XCTAssertEqual(AppAction<(String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, (Bool) -> Void), Void>.galleryOpenRecognizedLink.name, "gallery.openRecognizedLink")
        XCTAssertEqual(AppAction<Message, ((String) -> Void)?>.galleryStickerSender.name, "gallery.stickerSender")
        AppActions.register(.galleryOpenAdUrl) { _, _ in }
        AppActions.register(.galleryOpenInfo) { _, _ in }
        AppActions.register(.galleryShowShare) { _, _ in }
        AppActions.register(.galleryMakeCaption) { _, _ in NSAttributedString() }
        AppActions.register(.galleryMakeAdMessageText) { _, _ in NSAttributedString() }
        AppActions.register(.galleryShowAdAbout) { _, _ in }
        AppActions.register(.galleryShowTranslate) { _, _ in }
        AppActions.register(.galleryCanSendHere) { _, _ in false }
        AppActions.register(.gallerySendHere) { _, _ in }
        AppActions.register(.galleryOpenSharedMedia) { _, _ in }
        AppActions.register(.galleryOpenDownloadSearch) { _, _ in }
        AppActions.register(.galleryOpenRecognizedLink) { _, _ in }
        AppActions.register(.galleryStickerSender) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.galleryOpenAdUrl))
        XCTAssertTrue(AppActions.isRegistered(.galleryOpenInfo))
        XCTAssertTrue(AppActions.isRegistered(.galleryShowShare))
        XCTAssertTrue(AppActions.isRegistered(.galleryMakeCaption))
        XCTAssertTrue(AppActions.isRegistered(.galleryMakeAdMessageText))
        XCTAssertTrue(AppActions.isRegistered(.galleryShowAdAbout))
        XCTAssertTrue(AppActions.isRegistered(.galleryShowTranslate))
        XCTAssertTrue(AppActions.isRegistered(.galleryCanSendHere))
        XCTAssertTrue(AppActions.isRegistered(.gallerySendHere))
        XCTAssertTrue(AppActions.isRegistered(.galleryOpenSharedMedia))
        XCTAssertTrue(AppActions.isRegistered(.galleryOpenDownloadSearch))
        XCTAssertTrue(AppActions.isRegistered(.galleryOpenRecognizedLink))
        XCTAssertTrue(AppActions.isRegistered(.galleryStickerSender))
    }
}
