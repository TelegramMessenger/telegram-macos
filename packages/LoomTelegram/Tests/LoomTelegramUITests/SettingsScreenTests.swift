import XCTest
import LoomCore
@_spi(LoomTools) @testable import LoomUI
import LoomTelegram

extension SettingsScreenTests {
    private func click(_ view: any LoomPageView, _ point: CGPoint) throws {
        let window = try XCTUnwrap(view.window)
        let location = view.convert(point, to: nil)
        let down = try XCTUnwrap(mouse(.leftMouseDown, location: location, windowNumber: window.windowNumber, pressure: 1))
        let up = try XCTUnwrap(mouse(.leftMouseUp, location: location, windowNumber: window.windowNumber, pressure: 0))
        view.mouseDown(with: down)
        view.mouseUp(with: up)
        view.updateNow()
    }

    func testRowsShareBetaWidthAndDevicePixelCenterWhileResizing() throws {
        let view = LoomPlatformView.openPage(document: try document("SettingsScreen"), frame: CGRect(x: 0, y: 0, width: 360, height: 300))
        for scale: CGFloat in [1, 2] {
            _ = try XCTUnwrap(view as? LoomMacPageView).prepareScale(.init(percent: 100, backing: scale))
            for width: CGFloat in [360, 639, 640, 641, 650, 937, 360] {
                view.setFrameSize(CGSize(width: width, height: 300))
                view.updateNow()
                let expectedWidth = min(600, width - 40)
                let left = floor((width - expectedWidth) * scale / 2) / scale
                let row = try rect(view, "power")
                let next = try rect(view, "setting_0")
                XCTAssertEqual(row.minX, left, "width \(width), scale \(scale)")
                XCTAssertEqual(row.width, expectedWidth)
                XCTAssertEqual(next.minX, left)
                XCTAssertEqual(next.width, expectedWidth)
                for id in ["heading", "footer"] {
                    let label = try XCTUnwrap(view.element(withId: id))
                    XCTAssertEqual(view.rect(of: label).minX + label.style.padding.leading, left + 14)
                }
                let viewport = try XCTUnwrap(view.elements(where: { $0.kind == .scroll }).first)
                XCTAssertEqual(view.rect(of: viewport), CGRect(x: 0, y: 0, width: width, height: 300))
                XCTAssertEqual(viewport.style.background, .token("background"))
            }
        }
    }

    func testWideGuttersDoNotActivateRowsAndTheViewportStillScrolls() throws {
        let view = LoomPlatformView.openPage(document: try document("SettingsScreen"), frame: CGRect(x: 0, y: 0, width: 937, height: 300))
        mountWindow(view)
        defer { closeTestWindows(detach: true) }
        for (index, scale) in [CGFloat(1), 2].enumerated() {
            _ = try XCTUnwrap(view as? LoomMacPageView).prepareScale(.init(percent: 100, backing: scale))
            view.updateNow()
            let row = try rect(view, "power")
            try click(view, CGPoint(x: row.minX - 1 / scale, y: row.midY))
            try click(view, CGPoint(x: row.maxX + 1 / scale, y: row.midY))
            XCTAssertEqual(view.runtime.value(of: "taps"), .int(index * 2))
            try click(view, CGPoint(x: row.minX + 1 / scale, y: row.midY))
            try click(view, CGPoint(x: row.maxX - 1 / scale, y: row.midY))
            XCTAssertEqual(view.runtime.value(of: "taps"), .int((index + 1) * 2))
        }
        let before = try rect(view, "setting_3")
        view.scrollPage(to: 60, animated: false)
        view.updateNow()
        let after = try rect(view, "setting_3")
        XCTAssertEqual(try XCTUnwrap(view.pageScroll).scrollOffset.y, 60)
        XCTAssertEqual(after.minY, before.minY - 60)
        XCTAssertEqual(after.minX, before.minX)
        XCTAssertEqual(try XCTUnwrap(view.pageScroll).frame, view.bounds)
    }
}
