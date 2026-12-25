import Foundation
import LoomDocumentTesting
import XCTest

final class GroupCallDocumentTests: XCTestCase {
    private static let screens = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/GroupCallScreenUI/Loom")

    private func play(_ screen: String) throws {
        let outcome = try LoomDocumentTesting.play(screen, in: Self.screens)
        XCTAssertGreaterThan(outcome.count, 0)
        XCTAssertEqual(outcome.failures, [])
    }

    func testTheCallScreenKeepsItsRules() throws { try play("calls.groupcall") }
    func testTheNoticesKeepTheirRules() throws { try play("calls.groupcall.notices") }
    func testTheStatusItemKeepsItsRules() throws { try play("calls.groupcall.statusbar") }
    func testTheSettingsKeepTheirRules() throws { try play("calls.groupsettings") }
    func testTheStreamSetupKeepsItsRules() throws { try play("calls.rtmpstart") }
}
