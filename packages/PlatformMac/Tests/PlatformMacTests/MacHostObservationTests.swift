import AppKit
import PlatformServices
@testable import PlatformMac
import XCTest

final class MacHostObservationTests: XCTestCase {
    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 120), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    func testHostReportsEveryWindowItMovesTo() throws {
        let first = makeWindow(), second = makeWindow()
        defer { [first, second].forEach { $0.close() } }
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 50, height: 20))
        first.contentView?.addSubview(field)
        var windows: [ObjectIdentifier?] = []
        let host: PlatformHost = field
        let observation = host.observeHostWindow { windows.append($0.map(ObjectIdentifier.init)) }
        second.contentView?.addSubview(field)
        field.removeFromSuperview()
        XCTAssertTrue(windows.contains(ObjectIdentifier(second)))
        XCTAssertEqual(windows.last, .some(nil))
        let count = windows.count
        observation.cancel()
        first.contentView?.addSubview(field)
        XCTAssertEqual(windows.count, count)
    }

    func testWindowReportsFocusChangesUntilCancelled() {
        let window = makeWindow()
        defer { window.close() }
        let fields = [0, 40].map { NSTextField(frame: CGRect(x: 0, y: $0, width: 50, height: 20)) }
        fields.forEach { window.contentView?.addSubview($0) }
        var changes = 0
        let host: PlatformWindow = window
        let observation = host.observeFocus { changes += 1 }
        XCTAssertTrue(window.makeFirstResponder(fields[0]))
        XCTAssertGreaterThan(changes, 0)
        let count = changes
        observation.cancel()
        XCTAssertTrue(window.makeFirstResponder(fields[1]))
        XCTAssertEqual(changes, count)
    }
}
