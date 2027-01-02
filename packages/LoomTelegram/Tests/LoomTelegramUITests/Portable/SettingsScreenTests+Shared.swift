import XCTest
import LoomCompiler
import LoomCore
@_spi(LoomTools) import LoomUI
import LoomTelegram

final class SettingsScreenTests: WindowTestCase {
    func document(_ screen: String) throws -> Document {
        try LoomCompiler.compile(#"""
        state taps = 0
        \#(screen) {
            Header(text: "Settings heading").id("heading")
            Card {
                LinkRow(title: "Power Saving Mode", id: "power", value: "Disabled").onTap { taps += 1 }
            }
            Footer(text: "An explanation for this section.").id("footer")
            for row in range(20) {
                Card { LinkRow(title: "Setting \(row)", id: "setting_\(row)") }
            }
        }
        """#, prelude: LoomPrelude.telegram)
    }

    func rect(_ view: any LoomPageView, _ id: String) throws -> CGRect {
        view.rect(of: try XCTUnwrap(view.element(withId: id)))
    }

    func testColumnCanShareAScrollWithFullWidthRows() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0, alignment: .leading) {
                Rect().fillWidth().frame(height: 24).id("above")
                SettingsColumn {
                    Card { LinkRow(title: "Setting", id: "inside") }
                }
                Rect().fillWidth().frame(height: 24).id("below")
            }.fillWidth()
        }.background(.background).fillHeight()
        """
        let view = LoomPlatformView.openPage(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram), frame: CGRect(x: 0, y: 0, width: 936, height: 300))
        view.updateNow()
        let above = try rect(view, "above")
        let below = try rect(view, "below")
        let inside = try rect(view, "inside")
        XCTAssertEqual(above, CGRect(x: 0, y: 0, width: 936, height: 24))
        XCTAssertEqual(inside, CGRect(x: 168, y: 24, width: 600, height: 40))
        XCTAssertEqual(below, CGRect(x: 0, y: 65, width: 936, height: 24))
    }

    func testPlainScreenKeepsItsFullWidthRows() throws {
        let view = LoomPlatformView.openPage(document: try document("Screen"), frame: CGRect(x: 0, y: 0, width: 937, height: 300))
        view.updateNow()
        let row = try rect(view, "power")
        XCTAssertEqual(row.minX, 20)
        XCTAssertEqual(row.width, 897)
        XCTAssertEqual(try rect(view, "heading").minX, 0)
        XCTAssertEqual(try rect(view, "footer").minX, 0)
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.elements(where: { $0.kind == .scroll }).first)), view.bounds)
    }
}
