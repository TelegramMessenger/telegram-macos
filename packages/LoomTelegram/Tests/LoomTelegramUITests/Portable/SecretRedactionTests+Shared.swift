import Foundation
import XCTest
import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class SecretRedactionTests: XCTestCase {
    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    let source = """
    state pwd = ""
    state name = ""
    state copy = ""
    state show = false
    VStack(spacing: 8) {
        InputRow(text: $name, id: "name", placeholder: "Name")
        if show { InputRow(text: $pwd, id: "password", placeholder: "Password", secure: true) }
        Text(copy).id("echo")
        Button("Go") { copy = pwd; emit("submit", pwd, name) }
    }
    """

    func document() throws -> Document {
        try LoomCompilation.document(source, prelude: LoomPrelude.telegram, libraries: nil, trust: .user)
    }

    func testSecureSlotsAreFoundStaticallyAndLive() throws {
        let doc = try document()
        XCTAssertEqual(doc.secretSlots, [doc.slot(named: "pwd")!])
        let plain = try LoomCompilation.document("state a = \"\"\nTextField(\"x\", text: $a)", prelude: nil, libraries: nil, trust: .user)
        XCTAssertTrue(plain.secretSlots.isEmpty)
        let dynamic = try LoomCompilation.document("state a = \"\"\nstate s = true\nTextField(\"x\", text: $a).secure(s)", prelude: nil, libraries: nil, trust: .user)
        XCTAssertEqual(dynamic.secretSlots, [0])
        let view = LoomPlatformView.openPage(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        XCTAssertEqual(view.runtime.secretSlotNames, ["pwd"])
    }

    func testReloadDropsSecureState() throws {
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let view = LoomPlatformView.openPage(document: try document(), context: context, initialState: ["show": .bool(true), "pwd": .string("hunter22"), "name": .string("Ann")], frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        let leak = try LoomCompilation.document("state pwd = \"\"\nstate name = \"\"\nVStack { Text(pwd).id(\"leak\"); Text(name) }", prelude: nil, libraries: nil, trust: .user)
        view.update(context: context, document: leak)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "pwd"), .string(""))
        XCTAssertEqual(view.runtime.value(of: "name"), .string("Ann"))
    }
}
