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

    func testAScreenOutsideTheFamiliesCompilesWithTheCoreOnly() throws {
        guard bundle != nil else { throw XCTSkip("the prelude is not split in this tree") }
        let prepared = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        XCTAssertEqual(prepared.families(referencing: ["SettingsScreen { Label(text: \"x\") }"]).map(\.name), [])
        XCTAssertEqual(prepared.families(referencing: ["GiftTransferHeaderRibbon(h: [:])"]).map(\.name), ["stars"])
        XCTAssertNoThrow(try LoomCompiler.compile("SettingsScreen { Label(text: \"x\") }", prelude: prepared))
    }
}
