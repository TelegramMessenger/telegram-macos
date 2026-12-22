import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerInfoUI

final class PeerInfoStateTests: XCTestCase {
    func testEditingFirstNameDoesNotBorrowLastName() {
        for firstName in [nil, ""] as [String?] {
            XCTAssertEqual(userInfoEditingFirstName(testUser(firstName: firstName, lastName: "Smith"), bot: false), "")
        }
        XCTAssertEqual(userInfoEditingFirstName(testUser(firstName: "Ada", lastName: "Smith"), bot: false), "Ada")
    }

    func testUserStateSnapshotsAndManagedBalances() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(24))
        let start = UserInfoState(editingState: .init(editingFirstName: "Before", editingLastName: "Surname", editingNotes: nil),
                                  savingData: true, updatingPhotoState: nil, suggestingPhotoState: nil,
                                  businessHoursRevealed: false, businessHoursDisplayMyTimezone: true, showsBotInfo: false)
        let arguments = testUserArgs(peerId: peer, state: start)
        var published: [UserInfoState] = []
        let watch = arguments.statePromise.start(next: { if let value = $0 as? UserInfoState { published.append(value) } })
        defer { watch.dispose() }
        arguments.updateEditingNames(firstName: "After", lastName: nil, notes: .init(text: "New note", entities: []), refreshRows: false)
        XCTAssertEqual(published.count, 1)
        XCTAssertEqual(published.last?.editingState?.editingFirstName, "Before")
        arguments.openHours()
        XCTAssertEqual(published.last?.editingState?.editingFirstName, "After")
        XCTAssertNil(published.last?.editingState?.editingLastName)
        XCTAssertEqual(published.last?.editingState?.editingNotes?.text, "New note")
        XCTAssertTrue(published.last?.businessHoursRevealed == true)
        arguments.openHours()
        arguments.toggleDisplayZoneTime()
        XCTAssertTrue(published.last?.businessHoursRevealed == true && published.last?.businessHoursDisplayMyTimezone == false)
        arguments.showBotInfo()
        arguments.dismissEdition()
        XCTAssertTrue(published.last?.showsBotInfo == true && published.last?.savingData == false && published.last?.editingState == nil)
        XCTAssertEqual(published.first?.editingState?.editingLastName, "Surname")
        XCTAssertFalse(published.first?.businessHoursRevealed == true || published.first?.showsBotInfo == true)

        let stars = PeerInfoBalancePart(currency: .stars, text: "300")
        let ton = PeerInfoBalancePart(currency: .filledTon, text: "1.50")
        XCTAssertEqual(PeerInfoBalancePart.managed(ton: nil, stars: "300"), [stars])
        XCTAssertEqual(PeerInfoBalancePart.managed(ton: "1.50", stars: nil), [ton])
        XCTAssertEqual(PeerInfoBalancePart.managed(ton: "1.50", stars: "300"), [ton, stars])
        XCTAssertTrue(PeerInfoBalancePart.managed(ton: nil, stars: nil).isEmpty)
    }
}
