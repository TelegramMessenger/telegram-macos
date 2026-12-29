import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChromeSpecTests: XCTestCase {
    func testBarButtonsParseImageTextStatesAndMenu() {
        let value: Value = .list([
            .record(["id": .string("search"), "image": .string("icon.chatSearch"), "label": .string("VoiceOver.Common.Search")]),
            .record(["id": .string("edit"), "title": .string("Navigation.Edit"), "enabled": .bool(false)]),
            .record(["id": .string("more"), "image": .string("icon.chatActions"), "hidden": .bool(true), "menu": .bool(true)]),
        ])
        XCTAssertEqual(LoomBarButtonSpec.parse(value), [
            LoomBarButtonSpec(id: "search", kind: .image("icon.chatSearch"), label: "VoiceOver.Common.Search"),
            LoomBarButtonSpec(id: "edit", kind: .text("Navigation.Edit"), enabled: false),
            LoomBarButtonSpec(id: "more", kind: .image("icon.chatActions"), hidden: true, menu: true),
        ])
    }

    func testBarButtonsSkipInvalidItemsAndDuplicateIdsAndDefaultIdsToTheIndex() {
        let value: Value = .list([
            .record(["image": .string("icon.a")]),
            .string("junk"),
            .record(["id": .string("x")]),
            .record(["id": .string("0"), "title": .string("dup")]),
            .record(["title": .string("Navigation.Done")]),
        ])
        XCTAssertEqual(LoomBarButtonSpec.parse(value).map(\.id), ["0", "4"])
        XCTAssertEqual(LoomBarButtonSpec.parse(.null), [])
        XCTAssertEqual(LoomBarButtonSpec.parse(.record(["image": .string("icon.a")])), [])
    }

    func testSameButtonsIgnoresStateButNotShape() {
        let a = [LoomBarButtonSpec(id: "s", kind: .image("icon.a")), LoomBarButtonSpec(id: "e", kind: .text("Navigation.Edit"))]
        let titleChanged = [LoomBarButtonSpec(id: "s", kind: .image("icon.b"), hidden: true), LoomBarButtonSpec(id: "e", kind: .text("Navigation.Done"), enabled: false)]
        XCTAssertTrue(LoomBarButtonSpec.sameButtons(a, titleChanged), "a title, image, hidden or enabled change updates the existing buttons")
        XCTAssertFalse(LoomBarButtonSpec.sameButtons(a, Array(a.reversed())))
        XCTAssertFalse(LoomBarButtonSpec.sameButtons(a, [a[0], LoomBarButtonSpec(id: "e", kind: .image("icon.c"))]))
        XCTAssertFalse(LoomBarButtonSpec.sameButtons(a, [a[0], LoomBarButtonSpec(id: "e", kind: .text("Navigation.Edit"), menu: true)]))
        XCTAssertFalse(LoomBarButtonSpec.sameButtons(a, [a[0]]))
    }

    func testSectionsParseClampAndSelect() {
        let value: Value = .record(["titles": .list([.string("Stats.Statistics"), .string("Stats.Boosts")]), "selected": .int(1), "label": .string("VoiceOver.Stats.Sections")])
        XCTAssertEqual(LoomSectionsSpec.parse(value), LoomSectionsSpec(titles: ["Stats.Statistics", "Stats.Boosts"], selected: 1, label: "VoiceOver.Stats.Sections"))
        XCTAssertEqual(LoomSectionsSpec.parse(.record(["titles": .list([.string("A")]), "selected": .int(5)]))?.selected, 0)
        XCTAssertEqual(LoomSectionsSpec.parse(.record(["titles": .list([.string("A"), .string("B")]), "selected": .double(1)]))?.selected, 1)
        XCTAssertEqual(LoomSectionsSpec.parse(.record(["titles": .list([.string("A"), .string("B")]), "selected": .int(-3)]))?.selected, 0)
        XCTAssertNil(LoomSectionsSpec.parse(.record(["titles": .list([])])))
        XCTAssertNil(LoomSectionsSpec.parse(.list([.string("A")])))

        let selected = LoomSectionsSpec.selecting(0, in: value)
        XCTAssertEqual(LoomSectionsSpec.parse(selected)?.selected, 0)
        XCTAssertEqual(LoomSectionsSpec.parse(selected)?.titles, ["Stats.Statistics", "Stats.Boosts"])
        XCTAssertEqual(LoomSectionsSpec.parse(selected)?.label, "VoiceOver.Stats.Sections")
    }

    func testSectionsParseIdsOnlyWhenTheyMatchTheTitles() {
        let value: Value = .record(["titles": .list([.string("A"), .string("B")]), "ids": .list([.string("media"), .string("files")]), "selected": .int(1)])
        XCTAssertEqual(LoomSectionsSpec.parse(value)?.ids, ["media", "files"])
        XCTAssertNil(LoomSectionsSpec.parse(.record(["titles": .list([.string("A"), .string("B")]), "ids": .list([.string("media")])]))?.ids)
        XCTAssertNil(LoomSectionsSpec.parse(.record(["titles": .list([.string("A")])]))?.ids)
        XCTAssertEqual(LoomSectionsSpec.parse(LoomSectionsSpec.selecting(0, in: value))?.ids, ["media", "files"])
    }

    func testSectionsReselectKeepsTheChildOrFallsBackToAnEarlierOne() {
        let old = ["members", "media", "files", "links", "voice"]
        XCTAssertEqual(LoomSectionsSpec.reselect(previous: old, selected: 2, in: ["stories", "members", "media", "files", "links", "voice"]), 3)
        XCTAssertEqual(LoomSectionsSpec.reselect(previous: old, selected: 2, in: ["members", "media", "links", "voice"]), 1)
        XCTAssertEqual(LoomSectionsSpec.reselect(previous: old, selected: 2, in: ["links", "voice"]), 1)
        XCTAssertEqual(LoomSectionsSpec.reselect(previous: old, selected: 0, in: ["links", "voice"]), 1)
        XCTAssertEqual(LoomSectionsSpec.reselect(previous: old, selected: 4, in: ["voice"]), 0)
        XCTAssertEqual(LoomSectionsSpec.reselect(previous: old, selected: 9, in: ["a", "b"]), 1)
        XCTAssertEqual(LoomSectionsSpec.reselect(previous: old, selected: 1, in: []), 0)
    }

    func testSectionsAndBarButtonsCompileAsMetaWithHandlers() throws {
        let source = """
        meta sections = "tabs"
        meta barButtons = "bar"
        state tabs = ["titles": ["Stats.Statistics", "Stats.Boosts"], "selected": 0]
        state bar = [["id": "search", "image": "icon.chatSearch"]]
        state log = []

        on section(index) { log = log + ["section \\(index)"] }
        on barButton(id) { log = log + [id] }

        Screen { Spacer().frame(height: 0) }
        """
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["sections"], .string("tabs"))
        XCTAssertEqual(document.meta["barButtons"], .string("bar"))
        let runtime = LoomRustSession(document: document, libraries: libraries, trust: .app)
        _ = runtime.flush()
        runtime.set("tabs", LoomSectionsSpec.selecting(1, in: runtime.value(of: "tabs")))
        XCTAssertTrue(runtime.handle("section", [.int(1)]))
        XCTAssertTrue(runtime.handle("barButton", [.string("search")]))
        _ = runtime.flush()
        XCTAssertEqual(LoomSectionsSpec.parse(runtime.value(of: "tabs"))?.selected, 1)
        XCTAssertEqual(runtime.value(of: "log"), .list([.string("section 1"), .string("search")]))
    }
}
