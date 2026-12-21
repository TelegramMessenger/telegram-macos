import LoomAppKit; import FoundationUtils; import Colors
import AppKit
import SwiftSignalKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testPasteboardKeepsExistingFilesInOrderWithDuplicates() throws {
        let context = try sharedCardAccount()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("first")
        let second = directory.appendingPathComponent("second")
        let missing = directory.appendingPathComponent("missing")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(InputPasteboardParser.canProccessPasteboard(pasteboard.platformPasteboard, context: context))
        let items = [first, missing, second, first].map { url in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            return item
        }
        XCTAssertTrue(pasteboard.writeObjects(items))
        XCTAssertFalse(InputPasteboardParser.canProccessPasteboard(pasteboard.platformPasteboard, context: context))
        var received: [URL]?
        _ = InputPasteboardParser.getPasteboardUrls(pasteboard.platformPasteboard, context: context).start(next: { received = $0 })
        XCTAssertEqual(received, [first, second, first])
    }
}
