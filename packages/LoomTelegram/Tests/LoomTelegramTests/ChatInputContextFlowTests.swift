import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputContextFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "InputContextHelper.swift:745-766 — Every update resets selection and highlight. Peers, commands and search select or highlight by mode. Hashtags only highlight.",
        "InputContextHelper.swift:783-787; TableView.swift:3575-3597 — An explicit index selects that row, clears the highlight and schedules centring after layout.",
        "InputContextHelper.swift:751-756 — Empty rows skip selection. An equal Escape mark skips selection and centring. Changed input clears the mark.",
        "InputContextHelper.swift:749; TableView.swift:4251-4271 — A replacement with no surviving identity resets the offset. A surviving identity preserves anchoring.",
        "TableView.swift:3292-3383 — Down and Up select the first or last row when no row is selected, wrap and reveal the correct edge without a previous id.",
        "TableView.swift:3385-3478 — Highlight navigation skips selection in the current direction, uses the start as fallback only with a previous highlight, and reveals with that previous id.",
        "InputContextHelper.swift:366-448 — Down and Up take the key. Left and Right pass. Return, Tab and Escape pass with no selected row.",
        "InputContextHelper.swift:453-542 — Return activates all five row kinds. Locked commands show a tooltip and clear selection only for a shown row.",
        "InputContextHelper.swift:544-594 — Tab completes peers, commands and regular hashtags. It takes the key for quick hashtags and messages without an action.",
        "InputContextHelper.swift:440-448 — Escape clears only selection, preserving the highlight, and marks the current input.",
        "InputContextHelper.swift:733-737; TableView.swift:3575-3597 — A tap selects the row, clears the highlight and activates it even when it was already selected.",
        "Search pagination belongs to the session's scroll callback.",
        "InputContextHelper.swift:217-226; ContextCommandRowItem.swift:38-40; ContextHashtagRowItem.swift:82-88; ContextSearchQuickHashtag.swift:55-57; ContextSearchMessageItem.swift:138,306-321 — All five heights and the selected, highlighted and last-row separator rules.",
        // host:
        "InputContextHelper.swift:455-456,467-474,504-537,546-550,579-589 — Native calls insert peers, send or complete commands, replace the hashtag range, mark the channel badge, or notify selection before focusing the message.",
        // host:
        "InputContextHelper.swift:366-448; Window.swift:686-706 — The helper remains the sole panel key owner, maps pass to the legacy result, leaves Command-arrows alone and rejects Return in Global Search.",
        // host:
        "TableView.swift:1537-1603 — Placement reports one callback when the offset changes. Downward pagination requires a changed rect, a visible range near the end and a 50 ms throttle, outside keyboard reveal placement.",
        // host:
        "InputContextHelper.swift:467-472; ContextSearchMessageItem.swift:371 — Tooltips use the visible command's rect and the message's 300-character preview.",
        // host:
        "ShortPeerRowView.swift:205-222,374,845-851; ContextCommandRowItem.swift:93-114; ContextHashtagRowItem.swift:74-96; ContextSearchQuickHashtag.swift:115-143,175-195; ContextSearchMessageItem.swift:262-275,306-327 — Native glyph, avatar, badge, separator and selection geometry and colours.",
        // host:
        "ShortPeerRowItem.swift:638-713; ContextCommandRowItem.swift:46-57; ContextHashtagRowItem.swift:44-50; ContextSearchQuickHashtag.swift:76-86; ContextSearchMessageItem.swift:229-240 — Accessible role, label, value and selected state match TableRowItem.",
    ]

    private final class Calls {
        var events: [String] = []
        var input = "@a"
        var marked: String?
        var locked = false
        var shown = true
        weak var runtime: LoomRuntime?
    }

    private func run(highlightOnly: Bool, lazy: Bool = false) throws -> (LoomRuntime, Calls) {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.inputcontext.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("inputContext.inputText") { [weak calls] _ in .string(calls?.input ?? "") }
        libraries.implement("inputContext.escapeMarked") { [weak calls] args in .bool(calls?.marked == args[0].text) }
        libraries.implementAction("inputContext.markEscape") { [weak calls] args, _ in calls?.marked = args[0].text }
        libraries.implementAction("inputContext.clearEscape") { [weak calls] _, _ in calls?.marked = nil }
        libraries.implementAction("inputContext.activate") { [weak calls] args, _ in
            guard let calls else { return }
            if calls.locked {
                if calls.shown {
                    calls.events.append("slowModeTooltip " + args[0].text)
                    calls.runtime?.handle("slowModeTooltipShown")
                }
            } else {
                calls.events.append("activate " + args[0].text)
            }
        }
        for action in ["complete", "center", "scrollTop"] {
            libraries.implementAction("inputContext." + action) { [weak calls] args, _ in
                calls?.events.append(([action] + args.map(\.text)).joined(separator: " "))
            }
        }
        libraries.implementAction("ui.pass") { [weak calls] _, _ in calls?.events.append("pass") }
        libraries.implementAction("inputContext.keyboardReveal") { [weak calls] args, _ in
            calls?.events.append((["reveal"] + args.filter { $0 != .null }.map(\.text)).joined(separator: " "))
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), lazy: lazy, libraries: libraries, trust: .app)
        calls.runtime = runtime
        runtime.set("highlightOnly", .bool(highlightOnly))
        runtime.set("width", .int(400))
        return (runtime, calls)
    }

    private func row(_ id: String, _ kind: String = "peer", _ height: Int = 42) -> Value {
        .record(["id": .string(id), "kind": .string(kind), "height": .int(height), "title": .string(id),
                 "detail": .string("details"), "selectedDetail": .string("details"), "avatar": .string("avatar"), "label": .string(id)])
    }

    private func update(_ runtime: LoomRuntime, _ rows: [Value], _ kind: String = "mentions", index: Int = -1, resetToTop: Bool = false) {
        XCTAssertTrue(runtime.handle("update", [.list(rows), .string(kind), .int(index), .bool(resetToTop)]))
    }

    private func key(_ runtime: LoomRuntime, _ name: String) {
        XCTAssertTrue(runtime.handle("navKey", [.string(name)]), legacyBehaviors[6])
    }

    private func state(_ runtime: LoomRuntime, _ selected: String, _ highlighted: String, _ rule: Int,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(runtime.value(of: "selected")?.asString, selected, legacyBehaviors[rule], file: file, line: line)
        XCTAssertEqual(runtime.value(of: "highlighted")?.asString, highlighted, legacyBehaviors[rule], file: file, line: line)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id, !$0.style.hidden { result = $0 } }
        return result
    }

    private func layout(_ runtime: LoomRuntime) {
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 400, height: 400))
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        layout(runtime)
        let row = try XCTUnwrap(element(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    func testUpdatePlacementAndEscapeMark() throws {
        for highlightOnly in [false, true] {
            let (runtime, calls) = try run(highlightOnly: highlightOnly)
            let a = row("a"), b = row("b")
            for kind in ["mentions", "commands", "searchMessages", "hashtags"] {
                update(runtime, [a, b], kind)
                let highlights = highlightOnly || kind == "hashtags"
                state(runtime, highlights ? "" : "a", highlights ? "a" : "", 0)
                update(runtime, [a, b], kind, index: 0)
                state(runtime, "a", "", 1)
                update(runtime, [a, b], kind, index: 999)
                state(runtime, highlights ? "" : "a", highlights ? "a" : "", 1)
            }
            update(runtime, [row("c"), row("d")], index: 1, resetToTop: true)
            XCTAssertTrue(calls.events.isEmpty, legacyBehaviors[1])
            XCTAssertTrue(runtime.handle("placed"))
            XCTAssertEqual(calls.events, ["scrollTop", "center d"], legacyBehaviors[1])
            calls.events.removeAll()
            update(runtime, [row("c"), a])
            XCTAssertTrue(runtime.handle("placed"))
            XCTAssertTrue(calls.events.isEmpty, legacyBehaviors[3])
            update(runtime, [b], index: 0)
            key(runtime, "escape")
            XCTAssertEqual(calls.marked, calls.input, legacyBehaviors[9])
            update(runtime, [b], index: 0)
            state(runtime, "", "", 2)
            XCTAssertTrue(runtime.handle("placed"))
            XCTAssertTrue(calls.events.isEmpty, legacyBehaviors[2])
            update(runtime, [], index: 0)
            state(runtime, "", "", 2)
            XCTAssertEqual(calls.marked, calls.input, legacyBehaviors[2])
            calls.input = "@al"
            update(runtime, [b], index: 0, resetToTop: true)
            state(runtime, "b", "", 2)
            XCTAssertNil(calls.marked, legacyBehaviors[2])
            XCTAssertTrue(runtime.handle("placed"))
            XCTAssertEqual(calls.events, ["scrollTop", "center b"], legacyBehaviors[3])
            XCTAssertTrue(runtime.handle("placed"))
            XCTAssertEqual(calls.events, ["scrollTop", "center b"], legacyBehaviors[1])
        }
    }

    func testAppendingSearchResultsKeepsSelectionWithoutRecentering() throws {
        let (runtime, calls) = try run(highlightOnly: true)
        var rows = [row("a", "message", 44), row("b", "message", 44)]
        update(runtime, rows, "searchMessages", index: 0, resetToTop: true)
        XCTAssertTrue(runtime.handle("placed"))
        XCTAssertEqual(calls.events, ["scrollTop", "center a"])
        calls.events.removeAll()

        rows.append(row("c", "message", 44))
        update(runtime, rows, "searchMessages", index: 0)
        XCTAssertTrue(runtime.handle("placed"))
        XCTAssertEqual(runtime.value(of: "selected")?.asString, "a")
        XCTAssertTrue(calls.events.isEmpty)

        rows.append(row("d", "message", 44))
        update(runtime, rows, "searchMessages", index: 1)
        XCTAssertTrue(runtime.handle("placed"))
        XCTAssertEqual(calls.events, ["center b"])
        calls.events.removeAll()

        rows.append(row("e", "message", 44))
        update(runtime, rows, "searchMessages", index: 1)
        XCTAssertTrue(runtime.handle("placed"))
        XCTAssertEqual(runtime.value(of: "selected")?.asString, "b")
        XCTAssertTrue(calls.events.isEmpty)
    }

    func testSelectNextAndPrevious() throws {
        let (runtime, calls) = try run(highlightOnly: false)
        let rows = [row("a", "hashtag", 40), row("b", "hashtag", 40)]
        update(runtime, rows, "hashtags")
        state(runtime, "", "a", 0)
        key(runtime, "down")
        state(runtime, "a", "", 4)
        key(runtime, "up")
        state(runtime, "b", "", 4)
        key(runtime, "down")
        state(runtime, "a", "", 4)
        update(runtime, rows, "hashtags")
        key(runtime, "up")
        state(runtime, "b", "", 4)
        XCTAssertEqual(calls.events, ["reveal a top", "reveal b bottom", "reveal a top", "reveal b bottom"], legacyBehaviors[4])
    }

    func testHighlightSkipsSelectionAndFallsBackToStart() throws {
        let (runtime, calls) = try run(highlightOnly: true)
        let a = row("a"), b = row("b"), c = row("c")
        update(runtime, [a, b, c], index: 1)
        key(runtime, "down")
        state(runtime, "b", "a", 5)
        key(runtime, "down")
        state(runtime, "b", "c", 5)
        key(runtime, "up")
        state(runtime, "b", "a", 5)
        key(runtime, "up")
        state(runtime, "b", "c", 5)
        update(runtime, [a, b], index: 1)
        key(runtime, "up")
        state(runtime, "b", "a", 5)
        key(runtime, "down")
        state(runtime, "b", "b", 5)
        update(runtime, [a, b], index: 0)
        key(runtime, "down")
        key(runtime, "up")
        state(runtime, "a", "a", 5)
        update(runtime, [a], index: 0)
        key(runtime, "down")
        key(runtime, "up")
        state(runtime, "a", "", 5)
        XCTAssertEqual(calls.events, ["reveal a top", "reveal c top a", "reveal a bottom c", "reveal c bottom a",
                                      "reveal a bottom", "reveal b top a", "reveal b top", "reveal a bottom b"], legacyBehaviors[5])
    }

    func testPassActivateCompleteAndTap() throws {
        for highlightOnly in [false, true] {
            let (runtime, calls) = try run(highlightOnly: highlightOnly)
            update(runtime, [row("a", "hashtag", 40)], "hashtags")
            for name in ["return", "tab", "escape", "left", "right"] { key(runtime, name) }
            state(runtime, "", "a", 6)
            XCTAssertEqual(calls.events, Array(repeating: "pass", count: 5), legacyBehaviors[6])
            for (kind, query) in [("peer", "mentions"), ("command", "commands"), ("hashtag", "hashtags"),
                                  ("quickHashtag", "hashtags"), ("message", "searchMessages")] {
                let rows = [row("a", kind), row("b", kind)]
                update(runtime, rows, query, index: 0)
                calls.events.removeAll()
                key(runtime, "return")
                key(runtime, "tab")
                let completes = kind != "quickHashtag" && kind != "message"
                XCTAssertEqual(calls.events, completes ? ["activate a", "complete a"] : ["activate a"], legacyBehaviors[8])
                runtime.set("highlighted", .string("b"))
                key(runtime, "escape")
                state(runtime, "", "b", 9)
                calls.events.removeAll()
                try tap("b", in: runtime)
                try tap("b", in: runtime)
                state(runtime, "b", "", 10)
                XCTAssertEqual(calls.events, ["activate b", "activate b"], legacyBehaviors[10])
                calls.marked = nil
            }
        }
    }

    func testSlowModeAndClear() throws {
        for highlightOnly in [false, true] {
            let (runtime, calls) = try run(highlightOnly: highlightOnly)
            update(runtime, [row("a", "command", 40)], "commands", index: 0)
            calls.locked = true
            calls.shown = false
            key(runtime, "return")
            state(runtime, "a", "", 7)
            XCTAssertTrue(calls.events.isEmpty, legacyBehaviors[7])
            calls.shown = true
            key(runtime, "return")
            state(runtime, "", "", 7)
            try tap("a", in: runtime)
            state(runtime, "", "", 7)
            XCTAssertEqual(calls.events, ["slowModeTooltip a", "slowModeTooltip a"], legacyBehaviors[7])
            calls.events.removeAll()
            for kind in ["mentions", "commands", "hashtags", "searchMessages"] {
                update(runtime, [row("a")], kind)
                XCTAssertFalse(runtime.handle("scrollEnd"), legacyBehaviors[11])
            }
            XCTAssertTrue(calls.events.isEmpty, legacyBehaviors[11])
            XCTAssertTrue(runtime.handle("clear"))
            key(runtime, "down")
            key(runtime, "up")
            state(runtime, "", "", 6)
            XCTAssertTrue(calls.events.isEmpty, legacyBehaviors[6])
        }
    }

    func testHeightsAndSeparators() throws {
        for highlightOnly in [false, true] {
            let (runtime, _) = try run(highlightOnly: highlightOnly)
            let rows = [row("peer"), row("command", "command", 40), row("hashtag", "hashtag", 40),
                        row("quick", "quickHashtag", 44), row("message", "message", 44), row("last", "peer")]
            update(runtime, rows, "searchMessages", index: 0)
            layout(runtime)
            XCTAssertEqual(["peer", "command", "hashtag", "quick", "message", "last"].compactMap { element($0, in: runtime)?.frame.height }, [42, 40, 40, 44, 44, 42], legacyBehaviors[12])
            XCTAssertNil(element("separator-peer", in: runtime), legacyBehaviors[12])
            XCTAssertNil(element("separator-command", in: runtime), legacyBehaviors[12])
            XCTAssertNil(element("separator-last", in: runtime), legacyBehaviors[12])
            XCTAssertNotNil(element("separator-quick", in: runtime), legacyBehaviors[12])
            XCTAssertNotNil(element("separator-message", in: runtime), legacyBehaviors[12])
            update(runtime, rows, "hashtags", index: 2)
            layout(runtime)
            XCTAssertNil(element("separator-hashtag", in: runtime), legacyBehaviors[12])
            XCTAssertNotNil(element("separator-peer", in: runtime), legacyBehaviors[12])
            runtime.set("highlighted", .string("message"))
            layout(runtime)
            XCTAssertNil(element("separator-message", in: runtime), legacyBehaviors[12])
            update(runtime, rows, "searchMessages", index: 4)
            layout(runtime)
            XCTAssertNil(element("separator-message", in: runtime), legacyBehaviors[12])
            update(runtime, Array(rows.prefix(3)), "hashtags")
            layout(runtime)
            XCTAssertNil(element("separator-hashtag", in: runtime), legacyBehaviors[12])
            XCTAssertNotNil(element("separator-peer", in: runtime), legacyBehaviors[12])
        }
    }

    private func cellRow(_ id: String, _ kind: String, cells: Int, height: Int = 60) -> Value {
        let list: [Value] = (0..<cells).map { index in
            .record(["id": .string(id + ":" + String(index)), "media": .string("inputContextMedia:" + id + ":" + String(index) + "@0"),
                     "label": .string("sticker"), "x": .int(index * 64), "y": .int(0), "box": .int(56), "boxHeight": .int(56),
                     "width": .int(52), "height": .int(52)])
        }
        return .record(["id": .string(id), "kind": .string(kind), "height": .int(height), "title": .string(id),
                        "detail": .string(""), "label": .string(id), "cells": .list(list)])
    }

    private func styled(_ value: Value, _ fields: [String: Value]) -> Value {
        guard case let .record(record) = value else { return value }
        var merged: [String: Value] = [:]
        for key in record.keys { merged[key] = record[key] }
        for (key, field) in fields { merged[key] = field }
        return .record(LoomRecord(merged))
    }

    private func cell(_ runtime: LoomRuntime) -> Int? {
        runtime.value(of: "cell")?.asInt
    }

    func testStickerCellsMoveAcrossRows() throws {
        let (runtime, calls) = try run(highlightOnly: false)
        update(runtime, [cellRow("s1", "stickerRow", cells: 3), cellRow("s2", "stickerRow", cells: 2)], "stickers")
        state(runtime, "", "", 0)
        key(runtime, "right")
        XCTAssertEqual(calls.events, ["pass"])
        calls.events.removeAll()
        key(runtime, "down")
        state(runtime, "s1", "", 4)
        XCTAssertEqual(cell(runtime), 0)
        key(runtime, "right")
        key(runtime, "right")
        XCTAssertEqual(cell(runtime), 2)
        key(runtime, "right")
        state(runtime, "s2", "", 4)
        XCTAssertEqual(cell(runtime), 0)
        key(runtime, "left")
        state(runtime, "s1", "", 4)
        XCTAssertEqual(cell(runtime), 2)
        key(runtime, "return")
        key(runtime, "up")
        state(runtime, "s2", "", 4)
        XCTAssertEqual(cell(runtime), 1)
        XCTAssertEqual(calls.events, ["reveal s1 top", "reveal s2 top", "reveal s1 bottom", "activate s1:2", "reveal s2 bottom"])
    }

    func testInlineRowsSkipMediaAndSwallowReturn() throws {
        let (runtime, calls) = try run(highlightOnly: false)
        let result = styled(row("r", "inlineResult", 60), ["media": .string("inputContextMedia:r@0"), "mediaSize": .int(50), "textInset": .int(70),
                                                             "audio": .bool(false), "background": .string("clear")])
        let switchPeer = styled(row("sw", "switchPeer", 40), ["textColor": .string("#000000ff")])
        update(runtime, [switchPeer, cellRow("m", "mediaRow", cells: 2, height: 100), result], "inline")
        state(runtime, "", "", 0)
        key(runtime, "down")
        state(runtime, "sw", "", 4)
        key(runtime, "down")
        state(runtime, "sw", "", 4)
        key(runtime, "return")
        try tap("r", in: runtime)
        state(runtime, "r", "", 10)
        try tap("sw", in: runtime)
        state(runtime, "r", "", 10)
        XCTAssertEqual(calls.events, ["reveal sw top", "reveal sw top", "activate sw", "activate r", "activate sw:open"])
    }

    func testQuickReplySettingsRowIsNeverSelected() throws {
        let (runtime, calls) = try run(highlightOnly: false)
        let shortcut: [String: Value] = ["spans": .list([]), "selectedSpans": .list([]), "shortcutBadge": .string(""),
                                         "shortcutSelection": .string("accent")]
        update(runtime, [row("q", "quickReplySettings", 40), styled(row("x", "shortcut"), shortcut), styled(row("y", "shortcut"), shortcut)], "shortcut")
        state(runtime, "x", "", 0)
        key(runtime, "up")
        state(runtime, "x", "", 4)
        key(runtime, "down")
        key(runtime, "down")
        state(runtime, "x", "", 4)
        try tap("q", in: runtime)
        state(runtime, "x", "", 10)
        XCTAssertEqual(calls.events, ["reveal x bottom", "reveal y top", "reveal x top", "activate q:open"])
    }

    func testLazyHeightsAndRevealIdentity() throws {
        for highlightOnly in [false, true] {
            let (runtime, _) = try run(highlightOnly: highlightOnly, lazy: true)
            runtime.rowHeightHint = { _, value in
                guard case let .record(row) = value else { return nil }
                return row["height"]?.asDouble.map { CGFloat($0) }
            }
            let rows = [row("peer"), row("command", "command", 40), row("hashtag", "hashtag", 40),
                        row("quick", "quickHashtag", 44), row("message", "message", 44)]
            update(runtime, rows, "searchMessages")
            layout(runtime)
            XCTAssertEqual(runtime.root.contentSize.height, 210, legacyBehaviors[12])
            XCTAssertNil(element("message", in: runtime), legacyBehaviors[12])
            XCTAssertNotNil(runtime.realizeRow(withId: "message"), legacyBehaviors[12])
            layout(runtime)
            XCTAssertEqual(element("message", in: runtime)?.frame.height, 44, legacyBehaviors[12])
        }
    }
}
