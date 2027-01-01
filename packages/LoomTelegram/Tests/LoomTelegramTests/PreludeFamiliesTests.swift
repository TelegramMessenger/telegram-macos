import Foundation
import XCTest
@testable import LoomTelegram
import LoomCompiler
import LoomCore

final class PreludeFamiliesTests: XCTestCase {
    private var bundle: LoomPreludeBundle? { LoomPreludeBundle(LoomPrelude.telegram) }

    func testEveryFamilyIndexMatchesWhatTheParserDeclares() throws {
        guard let bundle else { throw XCTSkip("the prelude is not split in this tree") }
        XCTAssertFalse(bundle.families.isEmpty)
        for family in bundle.families {
            let declared = Set(LoomPreludeNames.declared(in: family.text))
            let names = LoomPreludeComponents.parse(family.text, docs: nil).map(\.name)
            XCTAssertEqual(Set(names).subtracting(declared), [], family.name)
            XCTAssertNoThrow(try LoomCompiler.PreparedPrelude(LoomPreludeBundle(core: bundle.core, families: [family]).text), family.name)
        }
    }

    func testTheCoreNeedsNoFamilyAndEveryContractIsDeclaredOnce() throws {
        guard let bundle else { throw XCTSkip("the prelude is not split in this tree") }
        let prepared = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        XCTAssertEqual(prepared.families(referencing: [""]).map(\.name), [])
        var owners: [String: String] = [:]
        for (name, text) in [("core", bundle.core)] + bundle.families.map({ ($0.name, $0.text) }) {
            for declared in LoomPreludeNames.declared(in: text) {
                XCTAssertNil(owners.updateValue(name, forKey: declared), "\(declared) is declared in \(owners[declared] ?? "") and \(name)")
            }
        }
        XCTAssertEqual(Set(LoomSkinContracts.all.keys.map(LoomSkinContracts.component)).subtracting(owners.keys), [])
    }

    func testExampleKeysDistinguishQuotedCallsAndCapitalizedLibraries() {
        let vocabulary = LoomScreenExampleVocabulary(components: ["Text"], libraries: ["Demo"])
        let line = #"Text("Demo.skip()").transition("softGrow").onTap { Demo.run() }"#
        XCTAssertEqual(LoomScreenExamples.uses(in: line, vocabulary: vocabulary).map(\.key), ["Text", ".transition", ".transition:softGrow", "Demo.run"])
    }

    func testAScanAnswerIsReadWholeOrRefused() throws {
        let words: [UInt32] = [1, 4, 0x7478_6554, 2, 1, 0, 1, 0, 4, 1, 1, 0, 2, 3, 7, 1]
        func bytes(_ words: [UInt32]) -> [UInt8] { words.flatMap { word in (0 ..< 4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } } }
        func read(_ answer: [UInt8]) -> (keys: [String], screens: [[LoomScreenExamples.RawUse]])? { LoomScreenExamples.readScan(answer, bases: [10, 20], end: 27) }
        let whole = try XCTUnwrap(read(bytes(words)))
        XCTAssertEqual(whole.keys, ["Text"])
        XCTAssertEqual(whole.screens.map { $0.map { [$0.key, $0.line, $0.start, $0.end, $0.count] } }, [[[0, 1, 0, 4, 1]], [[0, 2, 3, 7, 1]]])
        for length in 0 ..< words.count * 4 { XCTAssertNil(read(Array(bytes(words).prefix(length))), "\(length)") }
        XCTAssertNil(read(bytes(words + [0])))
        for place in [0, 1, 3, 4, 5, 7, 8, 10, 11, 13, 14] {
            var damaged = words
            damaged[place] = .max
            XCTAssertNil(read(bytes(damaged)), "\(place)")
        }
    }

    func testExamplesOfAFolderKeepTheirLinesWithWindowsLineEnds() throws {
        let vocabulary = LoomScreenExampleVocabulary(components: ["Text", "Card"], libraries: [])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-examples-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("// Card()\r\nCard {\r\n    Text(\"a\")\r\n}\r\n".utf8).write(to: folder.appendingPathComponent("demo.loom"))
        let file = try LoomScreenExamples.build(folder: folder, target: "Demo", vocabulary: vocabulary)
        XCTAssertEqual(file.lines, ["Card {", "Text(\"a\")"])
        XCTAssertEqual(file.uses["Card"]?.shown, [[0, 2, 0, 1]])
        XCTAssertEqual(file.uses["Text"]?.shown, [[0, 3, 1, 1]])
    }

    func testAScreenOutsideTheFamiliesCompilesWithTheCoreOnly() throws {
        guard bundle != nil else { throw XCTSkip("the prelude is not split in this tree") }
        let prepared = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        XCTAssertEqual(prepared.families(referencing: ["SettingsScreen { Label(text: \"x\") }"]).map(\.name), [])
        XCTAssertEqual(prepared.families(referencing: ["GiftTransferHeaderRibbon(h: [:])"]).map(\.name), ["stars"])
        XCTAssertNoThrow(try LoomCompiler.compile("SettingsScreen { Label(text: \"x\") }", prelude: prepared))
    }
}
