import Foundation
import PhotoEditing
import XCTest

final class CanvasToolSettingsTests: XCTestCase {
    func testSettingsStartWithThePenAndTheColorAndSizeOfEachTool() {
        let settings = CanvasToolSettings()
        XCTAssertEqual(settings.tool, .pen)
        XCTAssertNotEqual(settings, CanvasToolSettings(tool: .marker))
        XCTAssertEqual(CanvasTool.allCases.map { settings[$0].color.hexString }, ["FF453A", "FF8A00", "FFD60A", "34C759", "FFFFFF", "FFFFFF"])
        XCTAssertEqual(CanvasTool.allCases.map { settings[$0].size }, [0.23, 0.23, 0.75, 0.4, 0.5, 0.5])
        XCTAssertEqual(CanvasTool.allCases.filter(\.hasColor), [.pen, .arrow, .marker, .neon])
        XCTAssertEqual(CanvasTool.allCases.map(\.filterDistance), [2, 2, 3, 3, 2, 2])
    }

    func testSavedToolsKeepTheirNumbersAndTheOrderOfTheirValues() {
        let saved: [String: Any] = ["0": [0.1, 0.2, 0.3, 0.4, 0.5], "5": [1.0, 1.0, 1.0, 1.0, 0.75]]
        let settings = CanvasToolSettings(savedStates: saved, savedTool: 5)
        XCTAssertEqual(settings.tool, .eraser)
        XCTAssertEqual(settings[.pen].color, CanvasColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.4))
        XCTAssertEqual(settings[.pen].size, 0.5)
        XCTAssertEqual(settings[.eraser].size, 0.75)
        XCTAssertEqual(settings[.neon], CanvasTool.neon.defaultState)
        XCTAssertEqual(settings.savedStates["0"], [0.1, 0.2, 0.3, 0.4, 0.5])
        XCTAssertEqual(settings.savedStates.keys.sorted(), ["0", "1", "2", "3", "4", "5"])
        XCTAssertEqual(CanvasToolSettings(savedStates: settings.savedStates, savedTool: 5), settings)
    }

    func testDamagedValuesFallBackToTheDefaultsOfTheirToolOnly() {
        let saved: [String: Any] = ["0": [0.1, 0.2, 0.3, 0.4], "1": "arrow", "2": ["a", "b", "c", "d", "e"], "3": [0.0, 0.0, 0.0, 1.0, 7.0], "4": [0.0, 0.0, 0.0, 1.0, -7.0], "9": [0.0, 0.0, 0.0, 0.0, 0.0]]
        let settings = CanvasToolSettings(savedStates: saved, savedTool: 6)
        XCTAssertEqual(settings.tool, .pen)
        for tool in [CanvasTool.pen, .arrow, .marker, .eraser] {
            XCTAssertEqual(settings[tool], tool.defaultState)
        }
        XCTAssertEqual([settings[.neon].color, settings[.blur].color], [.black, .black])
        XCTAssertEqual([settings[.neon].size, settings[.blur].size], [1, 0])
        XCTAssertEqual(CanvasToolSettings(savedStates: [:], savedTool: -1), CanvasToolSettings())
        XCTAssertEqual(CanvasToolSettings(savedStates: ["0": [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]], savedTool: 0), CanvasToolSettings())
    }

    func testAColorIsReadFromHexRoundedAndClampedForHexAndStoredByComponent() throws {
        let color = CanvasColor(rgb: 0x336699, alpha: 0.5)
        XCTAssertEqual([color.red, color.green, color.blue, color.alpha], [0.2, 0.4, 0.6, 0.5])
        XCTAssertEqual(color.withAlpha(1), CanvasColor(rgb: 0x336699))
        XCTAssertEqual(color.hexString, "336699")
        XCTAssertEqual(CanvasColor(red: 1.4, green: -0.2, blue: 0.501).hexString, "FF0080")
        XCTAssertEqual(CanvasColor(red: 1, green: 0, blue: 0).lightness, 0.2126)
        XCTAssertEqual(CanvasColor(red: 0, green: 1, blue: 0).lightness, 0.7152)
        XCTAssertEqual(CanvasColor(red: 0, green: 0, blue: 1).lightness, 0.0722)
        let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(color)) as? [String: Double]
        XCTAssertEqual(stored, ["red": 0.2, "green": 0.4, "blue": 0.6, "alpha": 0.5])
    }
}
