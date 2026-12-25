import Foundation
import XCTest
@testable import ChatExport

final class ChatExportNameTests: XCTestCase {
    func testTheNeutralNameKeepsThePrefixAndOnlyAPlainExtension() {
        func neutral(_ name: String, isDirectory: Bool = false) -> String { ChatExportName(name, prefix: "12_", isDirectory: isDirectory).neutral.component(lengthUnit: .utf8) }
        XCTAssertEqual(neutral("a\u{378}b.PDF"), "12_file.PDF")
        XCTAssertEqual(neutral("a\u{378}b.library-ms"), "12_file.library-ms")
        for name in ["report", "a.t\u{378}t", "a.b c", "a." + String(repeating: "x", count: 40)] { XCTAssertEqual(neutral(name), "12_file") }
        XCTAssertEqual(neutral("a\u{378}b.pdf", isDirectory: true), "12_chat")
    }

    func testLongNamesFitTheFileSystemAndKeepTheirExtension() throws {
        let root = try makeDirectory()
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

    func testNamesAreValidOnWindows() {
        func name(_ raw: String, prefix: String = "", isDirectory: Bool = false) -> String {
            return ChatExportName(raw, prefix: prefix, defaultExtension: "txt", isDirectory: isDirectory).component(lengthUnit: .windows)
        }
        XCTAssertEqual(name("NUL"), "_NUL.txt")
        XCTAssertEqual(name("com1.tar.gz"), "_com1.tar.gz")
        XCTAssertEqual(name("NUL", prefix: "7_"), "7_NUL.txt")
        XCTAssertEqual(name("Tom & Co. . ", prefix: "ChatExport_", isDirectory: true), "ChatExport_Tom & Co")
        XCTAssertEqual(name("a\u{1}b\u{202E}gnp.exe", prefix: "7_"), "7_a_b_gnp.exe")
        XCTAssertEqual(name("...", isDirectory: true), "_")

        let long = String(repeating: "a", count: 243) + ". tail"
        XCTAssertEqual(name(long, prefix: "ChatExport_", isDirectory: true), "ChatExport_" + String(repeating: "a", count: 243))
        for character in ["a", "ж", "😀", "👨‍👩‍👧"] {
            let fitted = name(String(repeating: character, count: 300) + ".pdf", prefix: "7_")
            XCTAssertLessThanOrEqual(fitted.utf16.count, 255)
            XCTAssertGreaterThan(fitted.utf16.count, 255 - character.utf16.count)
            XCTAssertTrue(fitted.hasSuffix(character + ".pdf"), fitted)
        }
    }

    func testUsesActualSpaceForFilePrefixAndExtension() throws {
        let root = try makeDirectory()

        let prefix = "1_"
        let extensionPart = ".presentationformat"
        let stem = String(repeating: "a", count: 255 - prefix.count - extensionPart.count)
        let fitting = prefix + stem + extensionPart
        XCTAssertEqual(ChatExportName(stem + extensionPart, prefix: prefix, defaultExtension: "pdf").component(lengthUnit: .utf8), fitting)
        XCTAssertEqual(ChatExportName(stem + "x", prefix: prefix, defaultExtension: "presentationformat").component(lengthUnit: .utf8), fitting)
        try Data().write(to: root.appendingPathComponent(fitting))
        let attachment = ChatExportName("a/b: c/\u{301}d", prefix: prefix, defaultExtension: "txt").availableURL(in: root)
        XCTAssertEqual(attachment.lastPathComponent, "1_a_b_ c_\u{301}d.txt")
        try Data().write(to: attachment)
    }

    func testByteLimitedVolumeCountsMultibyteCharactersAndCollisionSuffixes() throws {
        let root = try makeDirectory()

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
        let notYetCreated = root.appendingPathComponent("future", isDirectory: true)
        XCTAssertEqual(name.availableURL(in: notYetCreated).lastPathComponent, prefix + cyrillic)
        XCTAssertEqual(name.availableURL(in: root).lastPathComponent, prefix + cyrillic)
        try Data().write(to: root.appendingPathComponent(prefix + cyrillic))
        #endif
    }

    func testFourDigitFolderCollisionUsesValidComponent() throws {
        let root = try makeDirectory()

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
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }
}
