import Foundation
import LoomUI
@testable import WindowChrome
import XCTest

final class NavigationBarDirectionTests: XCTestCase {
    private func backButton(barX: Double, rightToLeft: Bool) throws -> CGRect {
        WindowChrome.install()
        let view = LoomPlatformView.openPage(document: try XCTUnwrap(NavigationBarStyle.loadBundled?()), context: LoomUIContext(theme: .light, localize: { $0 }),
                            initialState: ["w": 900, "h": 52, "barX": .double(barX), "barW": 600, "barH": 52, "bar": [
                                "back": ["kind": "back", "label": "Back"], "title": "General Settings", "status": "", "actions": []
                            ]], frame: CGRect(x: 0, y: 0, width: 900, height: 52), trust: .app)
        (view as! LoomView).userInterfaceLayoutDirection = rightToLeft ? .rightToLeft : .leftToRight
        view.updateNow()
        return try XCTUnwrap(view.pageRect(id: "navigation.back"))
    }

    func testRightToLeftKeepsTheBarOverItsColumn() throws {
        for barX in [0.0, 300.0] {
            let left = try backButton(barX: barX, rightToLeft: false), right = try backButton(barX: barX, rightToLeft: true)
            XCTAssertEqual(right.minX - barX, barX + 600 - left.maxX, accuracy: 0.5, "barX \(barX)")
        }
    }
}
