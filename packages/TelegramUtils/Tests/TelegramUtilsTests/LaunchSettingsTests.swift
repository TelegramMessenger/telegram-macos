import Foundation
import TelegramUtils
import XCTest

final class LaunchSettingsTests: XCTestCase {
    func testPendingAndPreviousTextRoundTripWithoutPersistingNavigation() throws {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let legacy = Data("{\"at\":\"pending\",\"pt\":\"seen\"}".utf8)
        let decoded = try decoder.decode(LaunchSettings.self, from: legacy)
        XCTAssertEqual(decoded, LaunchSettings(applyText: "pending", previousText: "seen", navigation: nil))
        XCTAssertEqual(try encoder.encode(LaunchSettings(applyText: "pending", previousText: "seen", navigation: .settings)), legacy)
        XCTAssertEqual(try decoder.decode(LaunchSettings.self, from: Data("{}".utf8)), .defaultSettings)
        XCTAssertEqual(try encoder.encode(LaunchSettings.defaultSettings), Data("{}".utf8))
    }
}
