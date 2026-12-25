#if canImport(AppKit)
import AppKit
import LoomAppKit
#endif
import Foundation
import PlatformServices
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

        let urls = [first, missing, second, first]
        #if canImport(AppKit)
        let native = NSPasteboard.withUniqueName(), pasteboard = native.platformPasteboard
        defer { native.releaseGlobally() }
        func write() -> Bool {
            native.writeObjects(urls.map { url in
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                return item
            })
        }
        #else
        let pasteboard: PlatformPasteboard = MemoryPasteboard()
        func write() -> Bool { pasteboard.writeFileURLs(urls) }
        #endif
        XCTAssertTrue(InputPasteboardParser.canProccessPasteboard(pasteboard, context: context))
        XCTAssertTrue(write())
        XCTAssertFalse(InputPasteboardParser.canProccessPasteboard(pasteboard, context: context))
        var received: [URL]?
        _ = InputPasteboardParser.getPasteboardUrls(pasteboard, context: context).start(next: { received = $0 })
        XCTAssertEqual(received, [first, second, first])
    }
}
