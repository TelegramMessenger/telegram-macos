import CaptionText
import Foundation
import LoomCore
import LoomUI
import XCTest

private extension Value {
    var asRecord: LoomRecord? {
        guard case let .record(record) = self else { return nil }
        return record
    }
}

final class CaptionPanelTests: XCTestCase {
    private typealias Format = LoomCaptionSpans.Format

    private let font = LoomFont.systemFont(ofSize: 15)
    private let ink = LoomColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)

    private func content(_ text: String, _ marks: [(String, Format)] = []) -> LoomCaptionContent {
        LoomCaptionContent(LoomCaptionSpans(spans: [.init(text, font: font, color: ink)], formats: marks.map { ((text as NSString).range(of: $0.0), $0.1) }))
    }

    private func quoted(_ text: String) -> LoomCaptionSection {
        LoomCaptionSection(content(text, [(text, .quote(TextViewBlockQuoteData(id: 1, colors: .init(main: ink), collapsable: true)))]), font: font)
    }

    private func words(_ word: String, _ count: Int) -> String {
        Array(repeating: word, count: count).joined(separator: " ")
    }

    func testStoryCaptionFoldsToTwoLinesAndReservesTheMoreLabel() throws {
        for (start, word, rtl) in [("", "caption", false), ("", "שלום", true), ("", "\u{1F921}", false), ("Shabbat\n", "שלום", true), ("שבת שלום\n", "caption", false),
                                   ("שבת שלום לכולם מהחוף הכי יפה בארץ\n", "caption", true)] {
            let text = content(start + words(word, 80))
            let fold = LoomStoryCaptionFold(text, width: 220, revealed: false) { content("Show more") }
            let more = try XCTUnwrap(fold.more)
            XCTAssertTrue(fold.overflows)
            XCTAssertEqual(fold.shape.lines.count, 2)
            XCTAssertEqual(fold.shape.size, text.measure(width: 200, lineLimit: 2, reserve: more.shape.size.width).size)
            XCTAssertEqual(fold.moreRecord(.string("spans")), .record(["text": .string("spans"), "w": .double(Double(more.shape.size.width)),
                                                                       "h": .double(Double(more.shape.size.height)), "rtl": .bool(rtl)]), start + word)
        }
    }

    func testRevealedOrShortStoryCaptionHasNoMoreLabel() {
        func fold(_ text: String, revealed: Bool, width: CGFloat = 220) -> LoomStoryCaptionFold {
            LoomStoryCaptionFold(content(text), width: width, revealed: revealed) {
                XCTFail("the label is not needed")
                return content("Show more")
            }
        }
        let open = fold(words("caption", 80), revealed: true)
        XCTAssertGreaterThan(open.shape.lines.count, 2)
        XCTAssertFalse(open.overflows)
        for item in [open, fold("short", revealed: false), fold("", revealed: false), fold("", revealed: false, width: 10)] {
            XCTAssertNil(item.more)
            XCTAssertEqual(item.moreRecord(.string("spans")), .null)
        }
    }

    func testStoryCaptionAppearsAgainOnlyWhenItsLineCountChanges() throws {
        let state = LoomStoryCaptionState(), text = content(words("caption", 40))
        func settle(width: CGFloat) { state.settle(text.measure(width: width, lineLimit: nil)) }
        state.show(text, revealed: false, animated: false)
        settle(width: 200)
        settle(width: 200)
        XCTAssertEqual(state.serial, 1)
        XCTAssertFalse(state.appear)
        state.show(content(words("caption", 40)), revealed: true, animated: true)
        settle(width: 200)
        XCTAssertEqual(state.serial, 1)
        settle(width: 100_000)
        XCTAssertEqual(state.serial, 2)
        XCTAssertTrue(state.appear)
    }

    func testNewStoryTextHidesSpoilersAgain() {
        let state = LoomStoryCaptionState()
        state.show(content("a secret"), revealed: false, animated: true)
        state.paint.spoilersVisible = true
        state.show(content("a secret"), revealed: true, animated: true)
        XCTAssertTrue(state.paint.spoilersVisible)
        state.show(content("another secret"), revealed: true, animated: true)
        XCTAssertFalse(state.paint.spoilersVisible)
        state.clear()
        XCTAssertNil(state.content)
        XCTAssertEqual(state.emptyFields, ["on": .bool(false), "animated": .bool(false), "repost": .null])
    }

    func testRepostShowsLoadedTextAndHidesAnEmptyOne() {
        var repost = LoomStoryCaptionRepost(name: "Name", channel: true, group: false, placeholder: "Story", loadsText: true)
        XCTAssertTrue(repost.textVisible)
        repost.load("")
        XCTAssertFalse(repost.textVisible)
        XCTAssertEqual(repost.text, "")
        repost.load("text")
        XCTAssertTrue(repost.textVisible)
        repost.load(nil)
        XCTAssertFalse(repost.textVisible)
        XCTAssertEqual(repost.record, .record(["name": .string("Name"), "channel": .bool(true), "group": .bool(false), "text": .string("text"), "textVisible": .bool(false)]))
    }

    func testFoldKeepsOnlyItsLastGeneration() {
        var fold = LoomCaptionPanelFold()
        XCTAssertFalse(fold.cancel())
        let first = fold.begin(), target = CGRect(x: 1, y: 2, width: 3, height: 4)
        fold.move(to: target)
        XCTAssertEqual(fold.box((12, 3)), .record(["top": .double(12), "bottom": .double(3)]))
        XCTAssertEqual(fold.boxTop, 12)
        XCTAssertEqual(fold.target, target)
        let second = fold.begin()
        XCTAssertFalse(fold.isCurrent(first))
        XCTAssertTrue(fold.isCurrent(second) && fold.isActive)
        XCTAssertTrue(fold.cancel())
        XCTAssertFalse(fold.isCurrent(second) || fold.isActive)
    }

    func testFadesWaitForTheAnimationAndDropStaleOnes() throws {
        var fades = LoomCaptionPanelFades()
        XCTAssertNil(fades.refresh(collapsed: [0, 2], animated: false))
        XCTAssertEqual(fades.shown, [0, 2])
        XCTAssertNil(fades.refresh(collapsed: [0], animated: true))
        XCTAssertEqual(fades.shown, [0])
        let stale = try XCTUnwrap(fades.refresh(collapsed: [0, 1], animated: true))
        XCTAssertEqual(fades.shown, [0])
        let current = try XCTUnwrap(fades.refresh(collapsed: [1], animated: true))
        XCTAssertEqual(fades.shown, [])
        XCTAssertFalse(fades.settle(stale, collapsed: [0, 1]))
        XCTAssertTrue(fades.settle(current, collapsed: [1]))
        XCTAssertEqual(fades.shown, [1])
        fades.reset()
        XCTAssertFalse(fades.settle(current, collapsed: [1]))
        XCTAssertEqual(fades.shown, [])
    }

    func testKeysNeverComeBackAndFindTheirSection() {
        var keys = LoomCaptionPanelKeys()
        keys.renew(2)
        keys.renew(2)
        XCTAssertEqual(keys.serials, [3, 4])
        XCTAssertEqual(keys.index(textId: "caption.4"), 1)
        XCTAssertEqual(keys.index(target: LoomCaptionSectionLayout.linkTarget(serial: 3, "0")), 0)
        XCTAssertEqual(keys.index(target: LoomCaptionSectionLayout.dateTarget(serial: 4, 1)), 1)
        for target in ["", "s", "s1.0", "sx.0"] { XCTAssertNil(keys.index(target: target)) }
        keys.clear()
        XCTAssertNil(keys.index(textId: "caption.4"))
        keys.renew(1)
        XCTAssertEqual(keys.serials, [5])
    }

    func testMenuSelectionPassesOnlyBetweenSectionsOfOneKind() {
        let old = [LoomCaptionSection(content("same"), font: font), LoomCaptionSection(content("same"), font: font)]
        for section in old { _ = section.selectForMenu(NSRange(location: 0, length: 2)) }
        XCTAssertTrue(old.hasMenuSelection)
        let new = [LoomCaptionSection(content("same"), font: font), quoted("same"), LoomCaptionSection(content("same"), font: font)]
        for section in old + new { section.measure(width: 200) }
        XCTAssertEqual(old.map(\.shape.blocks.isEmpty), [true, true])
        XCTAssertEqual(new.map(\.shape.blocks.isEmpty), [true, false, true])
        new.inheritMenuSelection(from: old)
        XCTAssertEqual(new.map { $0.menuSelection?.length }, [2, nil, nil])
    }

    func testCollapsedSectionRecordsItsBlockAndFade() throws {
        let section = quoted(words("folded", 60)), plain = LoomCaptionSection(content("plain"), font: font)
        for item in [plain, section] { item.measure(width: 200) }
        XCTAssertEqual([plain, section].collapsedIndices, [1])
        func record(_ item: LoomCaptionSection, fades: Bool) throws -> LoomRecord {
            try XCTUnwrap(item.panelRecord(serial: 7, index: 1, text: [], headers: [(CGRect(x: 1, y: 2, width: 3, height: 4), NSRange(location: 0, length: 1))], fades: fades,
                                           spoken: "spoken") { _ in ["main": .string("ink")] }.asRecord)
        }
        let folded = try record(section, fades: true)
        XCTAssertEqual(folded["height"]?.asDouble, Double(section.size.height))
        XCTAssertEqual(folded["fadeLineBottom"]?.asDouble, Double(section.shape.lines[0].frame.maxY))
        XCTAssertEqual(folded["textId"], .string("caption.7"))
        XCTAssertEqual(folded["headers"], .list([.record(["index": .int(0), "x": .double(1), "y": .double(2), "width": .double(3), "height": .double(4)])]))
        guard case let .list(blocks)? = folded["disclosureBlocks"], let block = blocks.first?.asRecord else { return XCTFail("no block") }
        XCTAssertEqual(block["main"], .string("ink"))
        XCTAssertEqual(block["header"], .null)
        XCTAssertEqual(block["width"]?.asDouble, Double(section.shape.blocks[0].frame.width))
        let open = try record(plain, fades: false)
        XCTAssertEqual(open["fadeLineBottom"], .null)
        XCTAssertEqual(open["disclosureBlocks"], .list([]))
    }

    #if !canImport(CoreGraphics)
    func testStoryCaptionNamesItsTargetsAndRevealsSpoilers() throws {
        let date = TextViewFormattedDateData(text: "", date: 0), code = TextViewBlockQuoteData(id: 1, colors: .init(main: ink), isCode: true, header: .init(.init("copy", font: font, color: ink)))
        let text = "link today \u{1F921} secret\nlet a = 1"
        let content = content(text, [("link", .link("a")), ("today", .link(date)), ("\u{1F921}", .embedded(NSObject())), ("secret", .spoiler), ("let a = 1", .quote(code))])
        let state = LoomStoryCaptionState()
        state.show(content, revealed: true, animated: false)
        let fold = LoomStoryCaptionFold(content, width: 1000, revealed: true) { content }
        state.settle(fold.shape)
        let surface = LoomCaptionSurface(content: content, shape: fold.shape, includesLinks: true, ruler: clusterRuler, plain: { (self.font, self.ink) }) { _, _ in { _, _, glyphs in glyphs() } }
        func layout() throws -> LoomHostTextLayout {
            try XCTUnwrap(state.layout(content, shape: fold.shape, surface: surface, tint: ink, spoilerColor: ink, snap: { $0 }, isEmoji: { _ in true }))
        }
        XCTAssertEqual(try layout().emojis.map(\.id), ["storyCaption.emoji.1.0"])
        XCTAssertEqual(try layout().spoilers.map(\.range), [(text as NSString).range(of: "secret")])
        guard case let .link(link)? = state.target("0"), case .date? = state.target("1") else { return XCTFail("wrong targets") }
        XCTAssertEqual(link.value as? String, "a")
        XCTAssertNil(state.target("2"))
        XCTAssertEqual(state.codeText(at: 0), "let a = 1")
        XCTAssertNil(state.codeText(at: 1))
        guard case let .list(headers)? = state.fields(fold, text: .null, more: .null, spoken: "")["headers"] else { return XCTFail("no headers") }
        XCTAssertEqual(headers.count, 1)
        state.paint.spoilersVisible = true
        XCTAssertTrue(try layout().spoilers.isEmpty)
        state.removeTargets()
        XCTAssertNil(state.target("0"))
        XCTAssertTrue(state.emojis.isEmpty)
    }
    #endif
}
