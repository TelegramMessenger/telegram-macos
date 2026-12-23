@testable import ClientApp
import XCTest

final class ClientPagesTests: XCTestCase {
    func testASectionOfTheSidebarReplacesTheOneBefore() throws {
        let sample = try SampleApp(self)
        for (id, title) in [("privacy", "Privacy and Security"), ("notifications", "Notifications"), ("sessions", "Active Sessions"), ("stories", "Info"), ("privacy", "Privacy and Security")] {
            try sample.open(id, title)
            XCTAssertEqual(sample.app.screens["settings"]?.value("selected").asString, id)
        }
        try sample.open("notifications", "Notifications")
        try sample.leave()
        XCTAssertEqual(sample.app.screens["settings"]?.value("selected").asString, "")
    }
}
