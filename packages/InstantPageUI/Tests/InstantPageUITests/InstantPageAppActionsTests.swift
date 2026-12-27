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
        AppActions.unregister(.instantPageOpenUrl)
        super.tearDown()
    }

    func testInstantPageAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(String, MediaId?, Bool, PlatformWindow?, (CGFloat) -> Void, (Disposable?) -> Void), Void>.instantPageOpenUrl.name, "instantPage.openUrl")
        AppActions.register(.instantPageOpenUrl) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.instantPageOpenUrl))
    }
}
