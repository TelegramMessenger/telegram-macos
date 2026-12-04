import AppKit
import XCTest
import LoomCompiler
import LoomCore
@_spi(LoomTools) import LoomUI
import LoomTelegram

final class SettingsScreenTests: XCTestCase {
    private func document(_ screen: String) throws -> Document {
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

    private func rect(_ view: LoomView, _ id: String) throws -> CGRect {
        view.rect(of: try XCTUnwrap(view.element(id: id)))
    }

    private func click(_ view: LoomView, _ point: CGPoint) throws {
        let window = try XCTUnwrap(view.window)
        let location = view.convert(point, to: nil)
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        view.mouseDown(with: down)
        view.mouseUp(with: up)
        view.updateNow()
    }

    func testRowsShareBetaWidthAndDevicePixelCenterWhileResizing() throws {
        let view = LoomView(document: try document("SettingsScreen"), frame: CGRect(x: 0, y: 0, width: 360, height: 300))
        for scale: CGFloat in [1, 2] {
            view.setDeveloperRasterScale(scale)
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
                    let label = try XCTUnwrap(view.element(id: id))
                    XCTAssertEqual(view.rect(of: label).minX + label.style.padding.leading, left + 14)
                }
                let viewport = try XCTUnwrap(view.firstScroll())
                XCTAssertEqual(view.rect(of: viewport), CGRect(x: 0, y: 0, width: width, height: 300))
                XCTAssertEqual(viewport.style.background, .token("background"))
            }
        }
    }

    func testWideGuttersDoNotActivateRowsAndTheViewportStillScrolls() throws {
        let view = LoomView(document: try document("SettingsScreen"), frame: CGRect(x: 0, y: 0, width: 937, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.hostedViewsFollowScroll = true
        defer {
            window.contentView = nil
            window.close()
        }
        for (index, scale) in [CGFloat(1), 2].enumerated() {
            view.setDeveloperRasterScale(scale)
            view.updateNow()
            let row = try rect(view, "power")
            try click(view, CGPoint(x: row.minX - 1 / scale, y: row.midY))
            try click(view, CGPoint(x: row.maxX + 1 / scale, y: row.midY))
            XCTAssertEqual(view.runtime.value(of: "taps"), .int(index * 2))
            try click(view, CGPoint(x: row.minX + 1 / scale, y: row.midY))
            try click(view, CGPoint(x: row.maxX - 1 / scale, y: row.midY))
            XCTAssertEqual(view.runtime.value(of: "taps"), .int((index + 1) * 2))
        }
        let viewport = try XCTUnwrap(view.firstScroll())
        let before = try rect(view, "setting_3")
        view.scroll(viewport, toOffset: 60, animated: false)
        view.updateNow()
        let after = try rect(view, "setting_3")
        XCTAssertEqual(viewport.scrollOffset.y, 60)
        XCTAssertEqual(after.minY, before.minY - 60)
        XCTAssertEqual(after.minX, before.minX)
        XCTAssertEqual(view.rect(of: viewport), view.bounds)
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
        let view = LoomView(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram), frame: CGRect(x: 0, y: 0, width: 936, height: 300))
        view.updateNow()
        let above = try rect(view, "above")
        let below = try rect(view, "below")
        let inside = try rect(view, "inside")
        XCTAssertEqual(above, CGRect(x: 0, y: 0, width: 936, height: 24))
        XCTAssertEqual(inside, CGRect(x: 168, y: 24, width: 600, height: 40))
        XCTAssertEqual(below, CGRect(x: 0, y: 65, width: 936, height: 24))
    }

    func testPlainScreenKeepsItsFullWidthRows() throws {
        let view = LoomView(document: try document("Screen"), frame: CGRect(x: 0, y: 0, width: 937, height: 300))
        view.updateNow()
        let row = try rect(view, "power")
        XCTAssertEqual(row.minX, 20)
        XCTAssertEqual(row.width, 897)
        XCTAssertEqual(try rect(view, "heading").minX, 0)
        XCTAssertEqual(try rect(view, "footer").minX, 0)
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.firstScroll())), view.bounds)
    }
}
