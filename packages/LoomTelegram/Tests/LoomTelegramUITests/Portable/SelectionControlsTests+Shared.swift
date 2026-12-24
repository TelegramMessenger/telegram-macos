import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class SelectionControlsTests: WindowTestCase {
    func makeView(_ source: String) throws -> LoomView {
        try makeButtonTestView(source, windows: &windows, size: CGSize(width: 300, height: 200))
    }

    func testSwitchWithoutTintsKeepsTheThemeTracks() throws {
        let view = try makeView("VStack { Toggle(value: false) }")
        let toggle = try XCTUnwrap(element(view) { $0.kind == .toggle })
        XCTAssertNil(toggle.style.offTint)
        XCTAssertNil(toggle.style.disabledTint)
    }

    func testSwitchIsUncontrolledByDefaultAndControlledOnRequest() throws {
        let view = try makeView("state on = false\nVStack { Toggle(value: on).id(\"plain\"); Toggle(value: on).controlled().id(\"held\"); Toggle(value: on).controlled(false).id(\"off\"); RowSwitch(on: on, controlled: true).id(\"row\"); RowSwitch(on: on).id(\"rowPlain\"); SwitchRow(title: \"t\", on: on, id: \"sr\", controlled: true) }")
        var toggles: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .toggle { toggles.append($0) } }
        XCTAssertEqual(toggles.count, 6)
        XCTAssertEqual(toggles.map { $0.style.controlled }, [false, true, false, true, false, true])
    }

    func testRadioHasRadioRole() throws {
        let doc = try LoomCompiler.compile("VStack { Radio(selected: true); Checkbox(selected: false) }", prelude: LoomPrelude.telegram)
        let roles = doc.nodes.flatMap { $0.props.filter { $0.key == .accessibilityRole } }
        XCTAssertEqual(roles.count, 2)
    }
}
