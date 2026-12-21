import XCTest
import LoomCore
@testable import InputDataUI

final class LoomCancelButtonStateTests: XCTestCase {
    private func document(_ meta: LoomRecord, creator: Bool = false) -> Document {
        Document(title: "", state: [StateSlot(name: "isCreator", initial: .bool(creator)), StateSlot(name: "cancelKey", initial: .string("Modal.Cancel"))], nodes: [], meta: meta)
    }

    func testWithoutAStateSlotTheMetaTitleIsUsed() {
        let meta: LoomRecord = ["cancelButton": .string("Start")]
        XCTAssertEqual(LoomScreens.cancelButtonKey(meta: meta, state: [:], document: document(meta)), "Start")
        XCTAssertNil(LoomScreens.cancelButtonKey(meta: [:], state: [:], document: document([:])))
    }

    func testABooleanSlotShowsTheMetaTitleOnlyWhenTrue() {
        let meta: LoomRecord = ["cancelButton": .string("Start"), "cancelButtonState": .string("isCreator")]
        XCTAssertNil(LoomScreens.cancelButtonKey(meta: meta, state: [:], document: document(meta)))
        XCTAssertEqual(LoomScreens.cancelButtonKey(meta: meta, state: [:], document: document(meta, creator: true)), "Start")
        XCTAssertEqual(LoomScreens.cancelButtonKey(meta: meta, state: ["isCreator": .bool(true)], document: document(meta)), "Start")
        XCTAssertNil(LoomScreens.cancelButtonKey(meta: meta, state: ["isCreator": .bool(false)], document: document(meta, creator: true)))
    }

    func testAStringSlotIsTheTitleKey() {
        let meta: LoomRecord = ["cancelButtonState": .string("cancelKey")]
        XCTAssertEqual(LoomScreens.cancelButtonKey(meta: meta, state: [:], document: document(meta)), "Modal.Cancel")
        XCTAssertEqual(LoomScreens.cancelButtonKey(meta: meta, state: ["cancelKey": .string("")], document: document(meta)), "")
        XCTAssertNil(LoomScreens.cancelButtonKey(meta: meta, state: ["cancelKey": .null], document: document(meta)))
    }
}
