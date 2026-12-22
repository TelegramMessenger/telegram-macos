import AppKit
import LoomAppsCore
@testable import LoomAppsHost
import XCTest

final class LoomAppHostMenuTests: XCTestCase {
    @MainActor
    func testEditMenuSendsTextEditingShortcutsToTheResponderChain() throws {
        let pipe = Pipe()
        let channel = try XCTUnwrap(LoomAppChannel(duplicatingRead: pipe.fileHandleForReading.fileDescriptor,
                                                   write: pipe.fileHandleForWriting.fileDescriptor, label: "loomapps.menu-test"))
        defer { channel.close() }
        let menu = try XCTUnwrap(LoomAppHost(channel: channel, headless: true).makeMenu() as? NSMenu)
        let items = try XCTUnwrap(menu.items.last?.submenu).items.filter { !$0.isSeparatorItem }
        XCTAssertEqual(items.map(\.keyEquivalent), ["z", "Z", "x", "c", "v", "a"])
        XCTAssertEqual(items.compactMap { $0.action.map(NSStringFromSelector) },
                       ["undo:", "redo:", "cut:", "copy:", "paste:", "selectAll:"])
        XCTAssertTrue(items.allSatisfy { $0.target == nil })
    }

    func testSurfaceTerminationPolicyMatchesHeadlessFlag() throws {
        let pipe = Pipe()
        let channel = try XCTUnwrap(LoomAppChannel(duplicatingRead: pipe.fileHandleForReading.fileDescriptor,
                                                   write: pipe.fileHandleForWriting.fileDescriptor, label: "loomapps.surface-test"))
        defer { channel.close() }
        let headlessHost = LoomAppHost(channel: channel, headless: true)
        XCTAssertFalse(headlessHost.shouldTerminateAfterLastWindowClosed)
        let windowedHost = LoomAppHost(channel: channel, headless: false)
        XCTAssertTrue(windowedHost.shouldTerminateAfterLastWindowClosed)
    }
}
