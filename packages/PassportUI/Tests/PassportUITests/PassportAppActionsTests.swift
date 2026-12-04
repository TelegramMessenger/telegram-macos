import XCTest
import SecureIdUtils
import TGUIKit
import TelegramContext
@testable import PassportUI

final class PassportAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.passportShowDocumentsGallery)
        super.tearDown()
    }

    func testPassportAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<([SecureIdDocumentValue], Int, InteractionContentViewProtocol?), Void>.passportShowDocumentsGallery.name, "passport.showDocumentsGallery")
        XCTAssertFalse(AppActions.isRegistered(.passportShowDocumentsGallery))
        AppActions.register(.passportShowDocumentsGallery) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.passportShowDocumentsGallery))
        AppActions.unregister(.passportShowDocumentsGallery)
        XCTAssertFalse(AppActions.isRegistered(.passportShowDocumentsGallery))
    }
}
