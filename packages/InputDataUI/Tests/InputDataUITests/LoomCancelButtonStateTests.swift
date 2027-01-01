import XCTest
import LoomCore
import LoomUI
@testable import InputDataUI

final class LoomCancelButtonStateTests: XCTestCase {
    private func cancelTitle(_ meta: LoomRecord, state: [String: Value] = [:], creator: Bool = false) throws -> String? {
        UITestBootstrap.install()
        let slots = [StateSlot(name: "isCreator", initial: .bool(creator)), StateSlot(name: "cancelKey", initial: .string("Modal.Cancel"))]
        let document = Document(title: "", state: slots, nodes: [Node(kind: .text)], meta: meta.merging(["button": "Save"]))
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let window = UITestBootstrap.window(600, 500)
        defer { window.close() }
        let modal = LoomScreenModal(try LoomScreenController(.binary(document.encoded()), environment: LoomUIEnvironment { context }, state: state))
        LoomScreens.present(modal, for: window, style: .sheet.animated(false))
        defer { modal.closeDirectly(animationType: .noneDelayed(duration: 0)) }
        let footer = try XCTUnwrap(modal.modal?.record?.footer)
        return footer["hasCancel"] == true ? footer["cancel"]?.asString : nil
    }

    func testWithoutAStateSlotTheMetaTitleIsUsed() throws {
        XCTAssertEqual(try cancelTitle(["cancelButton": "Start"]), "Start")
        XCTAssertNil(try cancelTitle([:]))
    }

    func testABooleanSlotShowsTheMetaTitleOnlyWhenTrue() throws {
        let meta: LoomRecord = ["cancelButton": "Start", "cancelButtonState": "isCreator"]
        XCTAssertNil(try cancelTitle(meta))
        XCTAssertEqual(try cancelTitle(meta, creator: true), "Start")
        XCTAssertEqual(try cancelTitle(meta, state: ["isCreator": true]), "Start")
        XCTAssertNil(try cancelTitle(meta, state: ["isCreator": false], creator: true))
    }

    func testAStringSlotIsTheTitleKey() throws {
        let meta: LoomRecord = ["cancelButtonState": "cancelKey"]
        XCTAssertEqual(try cancelTitle(meta), "Modal.Cancel")
        XCTAssertNil(try cancelTitle(meta, state: ["cancelKey": ""]))
        XCTAssertNil(try cancelTitle(meta, state: ["cancelKey": .null]))
    }
}
