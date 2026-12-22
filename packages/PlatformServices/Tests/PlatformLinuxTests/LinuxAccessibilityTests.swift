import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxAccessibilityTests: XCTestCase {
    private final class Host: LinuxAccessibilityHost {
        var reduceMotion = false
        var reduceTransparency = true
        var rightToLeft = false
        var messages: [String] = []
        var changed: (() -> Void)?
        func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation { [weak self] in self?.changed = nil }
        }
        func announce(_ text: String) { messages.append(text) }
    }

    private final class Node: LinuxAccessible {
        var frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        var role: LinuxAccessibleRole = .control
        var accessibleName = ""
        var accessibleChildren: [LinuxAccessible] = []
    }

    func testCombinedChangeAndCancellation() {
        let service = LinuxAccessibility(host: Host())
        var calls = 0
        var token: PlatformObservation?
        token = service.observeAssistiveTechnology {
            XCTAssertTrue(service.switchControlEnabled && service.voiceOverEnabled)
            calls += 1
            token?.cancel()
        }
        service.updateAssistiveTechnology(screenReader: false, switchControl: false)
        service.updateAssistiveTechnology(screenReader: true, switchControl: true)
        service.updateAssistiveTechnology(screenReader: false, switchControl: true)
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(service.voiceOverEnabled)
    }

    func testAnnouncementsFollowScreenReader() {
        let host = Host(), service = LinuxAccessibility(host: host)
        service.announce("silent")
        service.updateAssistiveTechnology(screenReader: true, switchControl: false)
        for text in [" \n", "bad\0text", "Caffè ☕️"] { service.announce(text) }
        XCTAssertEqual(host.messages, ["Caffè ☕️"])
    }

    func testDisplayObservationLifetime() {
        let host = Host(), service = LinuxAccessibility(host: host)
        var calls = 0
        let token = service.observeDisplayOptions { calls += 1 }
        host.reduceMotion = true
        host.changed?()
        XCTAssertTrue(service.reduceMotion && service.reduceTransparency)
        token.cancel()
        host.changed?()
        XCTAssertEqual(calls, 1)
    }

    func testHeaderDirectionAndBodyOrder() {
        let host = Host(), service = LinuxAccessibility(host: host)
        let left = Node(), right = Node(), body = Node()
        right.frame.origin.x = 50
        body.frame.size.height = 18
        for rtl in [true, false] {
            host.rightToLeft = rtl
            let result = service.readingOrder([body, left, "tail"], header: ([right], left.frame))
            XCTAssertEqual(result.count, 4)
            XCTAssertTrue(result.first as? Node === (rtl ? right : left))
            XCTAssertTrue(result.dropFirst(2).first as? Node === body)
            XCTAssertEqual(result.last as? String, "tail")
        }
    }

    func testAuditCyclesAndSharedChildren() {
        let root = Node(), image = Node(), labeled = Node()
        root.role = .container
        image.role = .image
        labeled.accessibleName = "Send"
        root.accessibleChildren = [image, labeled, root, image, Node()]
        defer { root.accessibleChildren = [] }
        XCTAssertEqual(LinuxAccessibility(host: Host()).audit(root), ["unlabeledImage: root/0", "unlabeledControl: root/4"])
    }

    func testAuditBound() {
        let root = Node()
        root.accessibleChildren = (0..<5000).map { _ in Node() }
        XCTAssertEqual(LinuxAccessibility(host: Host()).audit(root).count, 4096)
    }
}
