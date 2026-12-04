import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools

final class DesignGuideTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }

    private func themeVocabulary() throws -> LoomThemeVocabulary {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tools/loom/theme/themes.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var colors = Set<String>()
        var fonts = Set<String>()
        for case let theme as [String: Any] in json.values {
            if let values = theme["colors"] as? [String: Any] { colors.formUnion(values.keys) }
            if let values = theme["fonts"] as? [String: Any] { fonts.formUnion(values.keys) }
        }
        return LoomThemeVocabulary(colors: colors, fonts: fonts)
    }

    func testEverySnippetCompilesWithTheTelegramPrelude() throws {
        let snippets = LoomDesignGuide.snippets
        XCTAssertGreaterThanOrEqual(snippets.count, 7)
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let libraries = LoomTelegramLibraries.registry()
        let theme = try themeVocabulary()
        for (index, snippet) in snippets.enumerated() {
            var warnings: [String] = []
            do {
                _ = try LoomCompiler.compile(snippet, prelude: prelude, libraries: libraries, theme: theme, warnings: { warnings.append("\($0)") })
            } catch {
                XCTFail("design snippet \(index + 1) does not compile: \(error)\n\(snippet)")
            }
            XCTAssertEqual(warnings, [], "design snippet \(index + 1)")
        }
    }

    func testDesignIsAHostDocsTopic() throws {
        XCTAssertTrue(LoomDocs.topics.contains(LoomDesignGuide.topic))
        let text = try XCTUnwrap(LoomDocs.text("design"))
        XCTAssertTrue(text.hasPrefix("# Telegram UI guidelines"))
        XCTAssertFalse(text.contains("{{"))
        XCTAssertTrue(LoomDocs.lookup("design snippets")?.contains("### Settings page in cards") ?? false)
        XCTAssertTrue(LoomDocs.lookup("design motion")?.contains("pressScale") ?? false)
        XCTAssertTrue(LoomDocs.search("glass radius")?.contains("design ›") ?? false)
        let spec = try XCTUnwrap(LoomAgentTools.specs.first { $0.name == "loom_docs" })
        XCTAssertTrue(spec.description.contains("design (Telegram UI guidelines)"))
    }
}
