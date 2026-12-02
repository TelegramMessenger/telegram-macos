import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class SelectColorParentFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "SelectColorParentController: glass Profile / Name tabs in the bar's centre over the two SelectColorController children; a click or a swipe switches them and the tab pill follows the pages",
        "Apply (and Return) saves the emoji status and the name and profile colours behind a progress modal, buying a selected collectible first, then goes back",
        "leaving the stack cancels a pending save; swipe-back only on the first tab",
    ]

    func testTabsApplyAndRemoval() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SelectColorUI/Sources/SelectColorUI/Loom/settings.selectcolor.parent.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        for name in ["apply", "deactivate"] {
            libraries.implementAction("selectColorParent." + name) { _, _ in calls.append(name) }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["sections"], .string("tabs"))
        XCTAssertEqual(document.meta["done"], .string("Modal.Apply"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        _ = runtime.flush()
        let spec = try XCTUnwrap(LoomSectionsSpec.parse(runtime.value(of: "tabs")))
        XCTAssertEqual(spec.titles, ["SelectColor.Tab.Profile", "SelectColor.Tab.Name"])
        XCTAssertEqual(spec.selected, 0)
        XCTAssertEqual(spec.label, "VoiceOver.Segment.ApplyColorTo")
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertTrue(runtime.handle("removed"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["apply", "deactivate"])
    }

    func testTheTabStripIsATabGroupWithTheSegmentsInside() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SelectColorUI/Sources/SelectColorUI/Loom/settings.selectcolor.tabs.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("selectColorParent.tabs") { _, _, update in
            update(.record(["tabs": .list([.string("Profile"), .string("Name")]), "selected": .int(0), "label": .string("Apply to")]))
            return {}
        }
        libraries.implementSource("selectColorParent.position") { _, _, update in
            update(.double(0))
            return {}
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        var tabs: Element?
        func visit(_ e: Element) {
            if e.style.id == "tabs" { tabs = e }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        let group = try XCTUnwrap(tabs?.parent)
        XCTAssertEqual(group.style.accessibilityRole, "tabGroup")
        XCTAssertEqual(group.style.accessibilityLabel, "Apply to")
    }
}
