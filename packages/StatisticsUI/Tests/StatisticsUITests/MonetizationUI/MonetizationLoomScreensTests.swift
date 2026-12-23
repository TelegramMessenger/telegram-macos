import XCTest
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import LoomAppKit; import Colors
import TelegramContext
@testable import StatisticsUI
final class MonetizationLoomScreensTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.monetizationAdMenuItems)
        super.tearDown()
    }

    func testMonetizationAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(Message, any ChatInteractionProtocol), Signal<[ContextMenuItem], NoError>>.monetizationAdMenuItems.name, "monetization.adMenuItems")
        AppActions.register(.monetizationAdMenuItems) { _, _ in .single([]) }
        XCTAssertTrue(AppActions.isRegistered(.monetizationAdMenuItems))
    }
}
