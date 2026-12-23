import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools
import LoomUI
@testable import AssistantStudio

final class AgentDocsTests: XCTestCase {
    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL
    static let vocabulary = LoomScreenExampleVocabulary(
        components: LoomScreenExampleVocabulary.preludeComponents(LoomPrelude.telegram).union(LoomSyntax.views),
        libraries: Set(LoomTelegramLibraries.registry().libraries.keys)
    )
    static let checkoutFiles: [LoomScreenExampleFile] = {
        let packages = repository.appendingPathComponent("packages")
        var out: [LoomScreenExampleFile] = []
        for package in (try? FileManager.default.contentsOfDirectory(atPath: packages.path).sorted()) ?? [] where package != "Loom" {
            let sources = packages.appendingPathComponent(package).appendingPathComponent("Sources")
            for target in (try? FileManager.default.contentsOfDirectory(atPath: sources.path).sorted()) ?? [] {
                let folder = sources.appendingPathComponent(target).appendingPathComponent("Loom")
                if FileManager.default.fileExists(atPath: folder.path),
                   let built = try? LoomScreenExamples.build(folder: folder, target: target, vocabulary: vocabulary) {
                    out.append(built)
                }
            }
        }
        return out
    }()
    static let checkoutExamples = LoomScreenExampleIndex(checkoutFiles)

    override func setUp() {
        super.setUp()
        LoomAgentDocs.install()
        LoomAgentDocs.examplesOverride = Self.checkoutExamples
    }

    override func tearDown() {
        LoomAgentDocs.examplesOverride = nil
        super.tearDown()
    }

    func testRankingAndSourceCoverage() {
        let cases: [(String, [String])] = [
            ("empty state", ["components/emptystate", "design/2.7-empty-loading-and-error-states", "design/3-empty-state", "design/empty-state"]),
            ("glass badge", ["design/5-glass-badge-with-a-rolling-counter", "design/4.4-badge-recipe"]),
            ("list insert animation", ["design/6-list-insert-and-remove", "design/3.4-lists-structural-animation-never-per-row", "design/scrolling-list-with-search-insert-and-remove", "animation/lists-and-structure"]),
            ("open a chat", ["library/navigate.chat"]),
            ("read unread count", ["telegram/telegram.chats.unreadsummary", "telegram/telegram.chats.peerunread", "telegram/telegram.chats.unreadpeerids"]),
            ("counter that rolls digits", ["modifier/counter", "design/3.3-numbers-and-text", "design/10-changing-numbers-and-labels", "design/5-glass-badge-with-a-rolling-counter"]),
            ("settings page with cards", ["design/settings-page-in-cards", "design/1-settings-section", "components/card"]),
            ("modal header", ["components/modalheader", "design/modal-with-the-host-header", "design/2.8-modals-and-sheets"]),
            ("RowSeparator", ["components/rowseparator"]),
            ("telegram.messages.recent", ["telegram/telegram.messages.recent"]),
            ("pageInset", ["components/pageinset", "prelude/design-constants", "design/2.1-tokens"]),
            ("number bounces when it changes", ["design/5.5-a-number-bounces-when-it-changes"]),
            ("stretched icon", ["design/5.4-a-tinted-icon-is-stretched-or-huge"]),
            ("theme colour tokens instead of hex", ["design/colors", "theme/colour-tokens", "design/2.9-avoid", "design/2.1-tokens"]),
            ("switch row", ["components/switchrow", "components/rowswitch"])
        ]
        let index = LoomDocs.searchIndex
        var top1 = 0
        var misses: [String] = []
        for (query, accepted) in cases {
            let ids = index.rank(query, limit: 3).map(\.section.id)
            let matches: (String) -> Bool = { id in accepted.contains { id == $0 || id.hasPrefix($0 + "#") } }
            if ids.first.map(matches) == true { top1 += 1 }
            if !ids.contains(where: matches) { misses.append(query) }
        }
        XCTAssertTrue(misses.isEmpty, "not in top 3: \(misses)")
        XCTAssertGreaterThanOrEqual(top1, cases.count - 3)
        let kinds = Set(index.sections.map(\.kind))
        for kind in ["language", "view", "modifier", "prelude", "design", "library", LoomPreludeComponents.topic, LoomAgentDocs.telegramTopic] {
            XCTAssertTrue(kinds.contains(kind), kind)
        }
        XCTAssertTrue(LoomDocs.lookup(LoomAgentDocs.telegramTopic)?.contains("telegram.chats.list") == true)
        XCTAssertTrue(LoomDocs.lookup(LoomPreludeComponents.topic)?.contains("EmptyState") == true)
        let hits = LoomAgentDocs.search("glass badge", limit: 5)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.allSatisfy { !$0.excerpt.isEmpty && LoomAgentDocs.section($0.id) != nil })
    }

    func testExamplesExtractionLookupAndSize() throws {
        let source = "import navigate\nstate rows = nil from chats.dialogRows()\non open(id) { navigate.chat(id) }\nScreen { Card { Row(id: \"a\") { RowTitle(text: \"A\") }.transition(\"softGrow\").glass(radius: 10); Text(\"\\(count)\").counter() } }"
        let vocabulary = LoomScreenExampleVocabulary(components: ["Screen", "Card", "Row", "RowTitle", "Text"], libraries: ["navigate", "chats"])
        let keys = Set(LoomScreenExamples.uses(in: source, vocabulary: vocabulary).map(\.key))
        for key in ["navigate.chat", "chats.dialogRows", "on open", "Screen", "Card", "Row", "RowTitle", "Text", ".transition", ".glass", ".counter"] {
            XCTAssertTrue(keys.contains(key), key)
        }
        XCTAssertFalse(keys.contains(".rows") || keys.contains(".chat"))
        let file = LoomScreenExamples.build(target: "Demo", screens: [("demo.one", source), ("demo.two", source)], vocabulary: vocabulary)
        XCTAssertEqual(file.uses[".counter"]?.more, [1])
        XCTAssertEqual(LoomScreenExamples.decode(try LoomScreenExamples.encode(file)), file)
        var broken = file
        broken.uses[".counter"] = LoomScreenExampleFile.Uses(shown: [[9, 1, 0, 1]], more: [])
        XCTAssertNil(LoomScreenExamples.decode(try LoomScreenExamples.encode(broken)))

        XCTAssertGreaterThan(Self.checkoutExamples.screenCount, 300)
        for query in [".counter()", "glass(", "navigate.chat", "transition(\"softGrow", "EmptyState", "SettingsScreen", "on appear"] {
            let result = Self.checkoutExamples.search(query)
            XCTAssertFalse(result.examples.isEmpty, query)
        }
        XCTAssertTrue(Self.checkoutExamples.search("SettingsPage").suggestions.contains("SettingsScreen"))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(LoomAgentDocs.examples(".counter()")))
        let total = try Self.checkoutFiles.reduce(0) { $0 + (try LoomScreenExamples.encode($1).count) }
        XCTAssertLessThan(total, 900_000)
    }

    func testComponentAndAPILookup() {
        let card = LoomAgentDocs.component("EmptyState")
        XCTAssertEqual(card["name"] as? String, "EmptyState")
        XCTAssertEqual(card["minimalExample"] as? String, "EmptyState()")
        XCTAssertGreaterThan(card["usedByScreens"] as? Int ?? 0, 3)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(card))
        XCTAssertEqual(LoomAgentDocs.component(".Card()")["takesContent"] as? Bool, true)
        XCTAssertEqual(LoomAgentDocs.component("SectionGap")["takesContent"] as? Bool, false)
        XCTAssertTrue((LoomAgentDocs.component("SettingsPage")["didYouMean"] as? [String])?.contains("SettingsScreen") == true)

        let open = LoomAgentDocs.api("open a chat")
        XCTAssertEqual((open["functions"] as? [[String: Any]])?.first?["name"] as? String, "navigate.chat")
        XCTAssertEqual((open["functions"] as? [[String: Any]])?.first?["import"] as? String, "import navigate")
        XCTAssertEqual((LoomAgentDocs.api("telegram.messages.recent")["functions"] as? [[String: Any]])?.first?["id"] as? String, "telegram.messages.recent")
        XCTAssertNotNil(LoomAgentDocs.api("zzqx nothing here")["note"])
    }

    func testDesignReviewRulesOfflineRenderAndMockScenario() throws {
        let bad = """
        state items = nil from demo.items()
        Screen {
            VStack(spacing: 7) {
                for item in items key item.id {
                    Row(id: item.id) { RowTitle(text: item.title) }.animation(duration: 0.3)
                }
            }
            Card {
                Card { Text("Hello there friend") }
            }
            Text("\\(count)").keyframes(scale: [1, 1.18, 1], restart: count)
            Rect().fillWidth().fillHeight().mask(image: "icon.back")
            Text("x").color("#3478F6").padding(h: 20)
            HStack { }.animation(duration: 0.6)
        }
        """
        let found = LoomDesignReview.findings(bad)
        XCTAssertEqual(Set(found.map(\.rule)), Set(LoomDesignReview.rules.map(\.id)))
        let ids = Set(LoomDocs.searchIndex.sections.map(\.id))
        XCTAssertTrue(found.allSatisfy { ids.contains($0.guide) && JSONSerialization.isValidJSONObject($0.json) })
        let clean = """
        state items = nil from demo.items()
        Screen {
            if items == nil { LoadingState() } else {
                SectionGap()
                Card {
                    for item in items key item.id {
                        Row(id: item.id) { RowTitle(text: item.title) }.transition("|fade/0.1/easeOut")
                    }
                }
            }
            Text("\\(count)").counter().animation(duration: 0.25)
        }
        """
        XCTAssertEqual(LoomDesignReview.findings(clean).map(\.rule), [])

        LoomCompilation.useInProcessCompiler()
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let themes: [(name: String, theme: LoomTheme)] = [("Day", .light), ("Night", .dark)]
        let okSource = """
        import chats
        state rows = nil from chats.dialogRows()
        Screen {
            SectionGap()
            Header(text: "Section")
            Card { Row(id: "a") { RowTitle(text: "Title") } }
        }
        """
        let rendered = LoomDesignReview.render(source: okSource, prelude: LoomPrelude.telegram, context: context, themes: themes, height: 300)
        XCTAssertEqual(rendered.errors, [])
        XCTAssertEqual(rendered.renders.count, 4)
        XCTAssertTrue(rendered.renders.allSatisfy { $0.png.starts(with: [0x89, 0x50, 0x4E, 0x47]) && !LoomDesignReview.isBlank($0.png) })
        let empty = LoomDesignReview.render(source: "Screen { }", prelude: LoomPrelude.telegram, context: context, themes: themes, height: 300)
        XCTAssertEqual(empty.renders.count, 4)
        XCTAssertTrue(empty.renders.allSatisfy { LoomDesignReview.isBlank($0.png) })
        XCTAssertFalse(LoomDesignReview.isBlank(Data("not an image".utf8)))
        XCTAssertFalse(LoomDesignReview.render(source: "Screen { Nope( }", prelude: LoomPrelude.telegram, context: context, themes: themes).errors.isEmpty)

        func first(_ json: Any) -> Value? { LoomDesignReview.firstValue(Value(json: json)) }
        XCTAssertEqual(first(["value": 3]), .int(3))
        XCTAssertEqual(first(["sequence": [["value": "a"], ["value": "b"]]]), .string("a"))
        XCTAssertEqual(first(["publish": [["value": 1, "delayMs": 10]]]), .int(1))
        XCTAssertNil(first(["error": "offline"]))
        let doc = try LoomCompilation.document("import chats\nstate rows = nil from chats.dialogRows()\nstate other = 1\nScreen { Text(\"x\") }",
                                               prelude: LoomPrelude.telegram, libraries: LoomDesignReview.offlineLibraries(), trust: .app)
        var scenario = LoomScenario()
        scenario.libraries = ["chats.dialogRows": Value(json: ["value": ["a", "b"]])]
        scenario.state = ["other": .int(2)]
        let state = LoomDesignReview.mockState(doc, scenario: scenario)
        XCTAssertEqual(state["rows"], Value(json: ["a", "b"]))
        XCTAssertEqual(state["other"], .int(2))
    }
}
