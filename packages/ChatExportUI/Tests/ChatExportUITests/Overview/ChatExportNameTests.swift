import Foundation
import XCTest
@testable import ChatExportUI

final class ChatExportNameTests: XCTestCase {
    func testLongNamesFitTheFileSystemAndKeepTheirExtension() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let lengthUnit = ChatExportName.LengthUnit.forVolume(containing: root)

        for character in ["a", "ж", "й", "😀", "👨‍👩‍👧"] {
            let base = String(repeating: character, count: 255)
            let prefix = "-2147483648_"
            let name = ChatExportName(base + ".pdf", prefix: prefix).component(lengthUnit: lengthUnit)
            XCTAssertTrue(name.hasPrefix(prefix + character) && name.hasSuffix(character + ".pdf"), name)
            try Data().write(to: root.appendingPathComponent(name))
            let folder = ChatExportName(base, prefix: "ChatExport_", isDirectory: true).component(lengthUnit: lengthUnit, suffix: "_999")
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
        XCTAssertEqual(ChatExportName(stem + extensionPart, prefix: prefix, defaultExtension: "pdf").component(lengthUnit: .utf8), fitting)
        XCTAssertEqual(ChatExportName(stem + "x", prefix: prefix, defaultExtension: "presentationformat").component(lengthUnit: .utf8), fitting)
        try Data().write(to: root.appendingPathComponent(fitting))
        XCTAssertEqual(ChatExportName("a/b: c.txt").component(lengthUnit: .utf8), "a_b_ c.txt")
    }

    func testByteLimitedVolumeCountsMultibyteCharactersAndCollisionSuffixes() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let prefix = "ChatExport_"
        let stem = String(repeating: "a", count: 240)
        let name = ChatExportName(stem + "жжж", prefix: prefix, isDirectory: true)
        XCTAssertEqual(name.component(lengthUnit: .decomposedUTF16), prefix + stem + "жжж")

        let expectedTails = ["жж"] + (2...9).map { "ж_\($0)" } + ["_10"]
        for tail in expectedTails {
            let candidate = name.availableURL(in: root, lengthUnit: .utf8)
            XCTAssertEqual(candidate.lastPathComponent, prefix + stem + tail)
            try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: false)
        }
    }

    func testDecomposedUTF16VolumeKeepsLongCyrillicName() throws {
        let prefix = "1_"
        let cyrillic = String(repeating: "ж", count: 240) + ".pdf"
        let name = ChatExportName(cyrillic, prefix: prefix)
        XCTAssertEqual(name.component(lengthUnit: .decomposedUTF16), prefix + cyrillic)
        #if os(macOS)
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notYetCreated = root.appendingPathComponent("future", isDirectory: true)
        XCTAssertEqual(name.availableURL(in: notYetCreated).lastPathComponent, prefix + cyrillic)
        XCTAssertEqual(name.availableURL(in: root).lastPathComponent, prefix + cyrillic)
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

    func testSuffixGrowthRefitsWholeCharactersAndKeepsOriginalBytes() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let cases: [(ChatExportName.LengthUnit, String, String, Int)] = [(.utf8, "export_", "👩‍💻", 11), (.decomposedUTF16, "x_", "é", 2)]
        for (unit, prefix, glyph, width) in cases {
            let name = ChatExportName(String(repeating: glyph, count: 150) + ".pdf", prefix: prefix)
            for index in 1...100 {
                let suffix = index == 1 ? "" : "_\(index)"
                let count = (255 - prefix.count - suffix.count - 4) / width
                let expected = prefix + String(repeating: glyph, count: count) + suffix + ".pdf"
                if [1, 2, 9, 10, 11, 99, 100].contains(index) {
                    XCTAssertEqual(name.availableURL(in: root, lengthUnit: unit).lastPathComponent, expected)
                    XCTAssertTrue(name.component(lengthUnit: unit, suffix: suffix).utf8.elementsEqual(expected.utf8))
                }
                try Data().write(to: root.appendingPathComponent(expected))
            }
        }
    }

    private func makeDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
