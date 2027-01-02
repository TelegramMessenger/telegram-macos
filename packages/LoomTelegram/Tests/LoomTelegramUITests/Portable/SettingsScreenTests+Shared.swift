import XCTest
import LoomCompiler
import LoomCore
@_spi(LoomTools) import LoomUI
import LoomTelegram

final class SettingsScreenTests: WindowTestCase {
    func document() throws -> Document {
        try LoomCompiler.compile(#"""
        state taps = 0
        SettingsScreen {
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
}
