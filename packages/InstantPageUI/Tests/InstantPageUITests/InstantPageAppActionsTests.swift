import Foundation
import XCTest
import ChatModeTypes
import Postbox
import SwiftSignalKit
import LoomCore; import LoomUI; import PlatformServices; import Colors
import TelegramContext
import TelegramCore
import InstantPageRendering
@testable import InstantPageUI

final class InstantPageAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.instantPageOpenPeer)
        AppActions.unregister(.instantPageOpenUrl)
        AppActions.unregister(.instantPageShowGallery)
        super.tearDown()
    }

    func testInstantPageAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PeerId, Bool, MessageId?, ChatInitialAction?), Void>.instantPageOpenPeer.name, "instantPage.openPeer")
        XCTAssertEqual(AppAction<(String, MediaId?, (CGFloat) -> Void, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, (Disposable?) -> Void), Void>.instantPageOpenUrl.name, "instantPage.openUrl")
        XCTAssertEqual(AppAction<([InstantPageMedia], Int, Any?), Void>.instantPageShowGallery.name, "instantPage.showGallery")
        AppActions.register(.instantPageOpenPeer) { _, _ in }
        AppActions.register(.instantPageOpenUrl) { _, _ in }
        AppActions.register(.instantPageShowGallery) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.instantPageOpenPeer))
        XCTAssertTrue(AppActions.isRegistered(.instantPageOpenUrl))
        XCTAssertTrue(AppActions.isRegistered(.instantPageShowGallery))
    }
}
