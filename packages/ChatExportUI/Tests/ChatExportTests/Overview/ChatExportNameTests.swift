import Foundation
import XCTest
@testable import ChatExport

final class ChatExportNameTests: XCTestCase {
    func testEveryPartOfANameReachesTheRule() {
        XCTAssertEqual(ChatExportName("NUL", defaultExtension: "txt").component(lengthUnit: .windows), "_NUL.txt")
        XCTAssertEqual(ChatExportName("a\u{378}b.pdf", prefix: "12_", isDirectory: true).neutral.component(lengthUnit: .utf8), "12_chat")
    }

    func testLongNamesFitTheFileSystemAndKeepTheirExtension() throws {
        let root = try makeExportDirectory()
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
        XCTAssertEqual((1 ... 2).map { _ in ChatExportName("Chat", isDirectory: true).createdFolder(in: root).lastPathComponent }, ["Chat", "Chat_2"])
    }

    func testDecomposedUTF16VolumeKeepsLongCyrillicName() throws {
        let prefix = "1_"
        let cyrillic = String(repeating: "ж", count: 240) + ".pdf"
        let name = ChatExportName(cyrillic, prefix: prefix)
        XCTAssertEqual(name.component(lengthUnit: .decomposedUTF16), prefix + cyrillic)
        #if os(macOS)
        let root = try makeExportDirectory()
        let notYetCreated = root.appendingPathComponent("future", isDirectory: true)
        XCTAssertEqual(name.availableURL(in: notYetCreated).lastPathComponent, prefix + cyrillic)
        XCTAssertEqual(name.availableURL(in: root).lastPathComponent, prefix + cyrillic)
        try Data().write(to: root.appendingPathComponent(prefix + cyrillic))
        #endif
    }

    func testSuffixGrowthRefitsWholeCharactersAndKeepsOriginalBytes() throws {
        let root = try makeExportDirectory()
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
}
