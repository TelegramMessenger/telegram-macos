import ColorPalette
import Foundation
import LoomCore
import TelegramTheme
import XCTest

final class ThemeExportTests: WiringTestCase {
    func testTheThemeOfTheAppIsSavedUnderItsOwnOrTheGivenName() throws {
        let directory = try folder()
        panels.willSave = { [unowned panels] in panels.answer = panels.saved.last.map { directory.appendingPathComponent($0) } }
        setDefaultTheme()
        let call = LoomCall(send: { _, _ in }), own = theme.colors.name
        func saved(_ name: String) throws -> ColorPalette {
            let file = directory.appendingPathComponent(name)
            waitUntil(name) { FileManager.default.fileExists(atPath: file.path) }
            return try XCTUnwrap(importPalette(file.path))
        }

        libraries.callAction("app.exportTheme", [], call)
        XCTAssertEqual(try saved(own + ".palette").name, own)

        libraries.callAction("app.exportTheme", ["Evening"], call)
        let evening = try saved("Evening.palette")
        XCTAssertEqual(evening.name, "Evening")
        XCTAssertEqual(evening.accent, theme.colors.accent)
        XCTAssertEqual(panels.saved, [own + ".palette", "Evening.palette"])
    }
}
