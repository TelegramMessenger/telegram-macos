import Foundation
import XCTest
@testable import ChatExportUI

final class ChatExportNameTests: XCTestCase {
    func testLongNamesFitTheFileSystemAndKeepTheirExtension() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        for character in ["a", "ж", "й", "😀", "👨‍👩‍👧"] {
            let base = String(repeating: character, count: 255)
            let prefix = "-2147483648_"
            let name = ChatExportName(base + ".pdf", prefix: prefix).component()
            XCTAssertTrue(name.hasPrefix(prefix + character) && name.hasSuffix(character + ".pdf"), name)
            try Data().write(to: root.appendingPathComponent(name))
            let folder = ChatExportName(base, prefix: "ChatExport_", isDirectory: true).component(suffix: "_999")
            XCTAssertTrue(folder.hasSuffix(character + "_999"), folder)
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: false)
        }
    }

    func testUsesActualSpaceForFilePrefixAndExtension() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let prefix = "1_"
        let extensionPart = ".presentationformat"
        let stem = String(repeating: "a", count: 255 - prefix.count - extensionPart.count)
        let fitting = prefix + stem + extensionPart
        XCTAssertEqual(ChatExportName(stem + extensionPart, prefix: prefix, defaultExtension: "pdf").component(), fitting)
        XCTAssertEqual(ChatExportName(stem + "x", prefix: prefix, defaultExtension: "presentationformat").component(), fitting)
        try Data().write(to: root.appendingPathComponent(fitting))
        XCTAssertEqual(ChatExportName("a/b: c.txt").component(), "a_b_ c.txt")

        #if os(macOS)
        let cyrillic = String(repeating: "ж", count: 240) + ".pdf"
        XCTAssertEqual(ChatExportName(cyrillic, prefix: prefix).component(), prefix + cyrillic)
        try Data().write(to: root.appendingPathComponent(prefix + cyrillic))
        #endif
    }

    func testFourDigitFolderCollisionUsesValidComponent() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let prefix = "ChatExport_"
        let title = String(repeating: "a", count: 255) + ".chat"
        let name = ChatExportName(title, prefix: prefix, isDirectory: true)
        for index in 1...999 {
            let suffix = index == 1 ? "" : "_\(index)"
            let candidate = String((prefix + title).prefix(255 - suffix.count)) + suffix
            try FileManager.default.createDirectory(at: root.appendingPathComponent(candidate), withIntermediateDirectories: false)
        }

        let folder = name.availableURL(in: root)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        XCTAssertEqual(folder.lastPathComponent, prefix + String(repeating: "a", count: 239) + "_1000")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 1_000)
    }

    func testOversizedFirstGraphemeKeepsBothFilesWithAnExtension() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let grapheme = "a" + String(repeating: "\u{301}", count: 300)
        let first = ChatExportName(grapheme + "first.pdf", prefix: "1_").availableURL(in: root)
        try Data([1]).write(to: first)
        let second = ChatExportName(grapheme + "second.pdf", prefix: "1_").availableURL(in: root)
        try Data([2]).write(to: second)
        XCTAssertEqual(first.lastPathComponent, "1_chat.pdf")
        XCTAssertEqual(second.lastPathComponent, "1_chat_2.pdf")
        XCTAssertEqual(try Data(contentsOf: first), Data([1]))
        XCTAssertEqual(try Data(contentsOf: second), Data([2]))
    }

    private func makeDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
