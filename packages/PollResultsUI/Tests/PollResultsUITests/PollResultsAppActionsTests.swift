import XCTest
import Postbox
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
@testable import PollResultsUI

final class PollResultsAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.pollResultsOpenPeerInfo)
        AppActions.unregister(.pollResultsMakeStickersPicker)
        super.tearDown()
    }

    func testPollResultsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<PeerId, Void>.pollResultsOpenPeerInfo.name, "pollResults.openPeerInfo")
        XCTAssertEqual(AppAction<(PeerId, any NewPollChatInteraction, (TelegramMediaFile) -> Void), LoomScreenHost?>.pollResultsMakeStickersPicker.name, "pollResults.makeStickersPicker")
        AppActions.register(.pollResultsOpenPeerInfo) { _, _ in }
        AppActions.register(.pollResultsMakeStickersPicker) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.pollResultsOpenPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.pollResultsMakeStickersPicker))
    }
}
