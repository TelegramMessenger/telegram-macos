@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientComposerTests: XCTestCase {
    private let command: UInt32 = 16, shift: UInt32 = 1

    private final class Window {
        var shown = FieldText(text: "", selection: 0 ..< 0)
        var changes = 0
    }

    private func composer(_ input: Updated_ChatTextInputState = Updated_ChatTextInputState()) -> (ClientComposer, Window) {
        let window = Window()
        let composer = ClientComposer(write: { window.shown = $0 }, changed: { window.changes += 1 })
        composer.show(input)
        return (composer, window)
    }

    private func edit(_ composer: ClientComposer, _ change: (inout LoomTextEdit) -> Void) {
        var edit = LoomTextEdit(composer.input.string, multiline: true)
        edit.select(composer.input.selectionRange)
        change(&edit)
        XCTAssertNil(composer.take(edit))
    }

    func testAStyleGoesOnTheSelectedTextAndOffAgain() {
        let (composer, window) = composer(Updated_ChatTextInputState(string: "one two", selectionRange: 4 ..< 7))
        XCTAssertTrue(composer.key("b", modifiers: command))
        XCTAssertEqual(composer.input.attributes, [.bold(4 ..< 7)])
        XCTAssertEqual(window.shown, FieldText(text: "one two", selection: 4 ..< 7))
        XCTAssertTrue(composer.key("b", modifiers: command))
        XCTAssertEqual(composer.input.attributes, [])
        _ = composer.key("z", modifiers: 0)
        XCTAssertEqual(composer.input.attributes, [.bold(4 ..< 7)])
        _ = composer.key("z", modifiers: 0)
        XCTAssertEqual(composer.input.attributes, [])
        _ = composer.key("z", modifiers: shift)
        XCTAssertEqual(composer.input.attributes, [.bold(4 ..< 7)])
    }

    func testASpoilerIsShadedInTheField() throws {
        let (composer, _) = composer(Updated_ChatTextInputState(string: "one two", selectionRange: 4 ..< 7)), ink = Ink(0, 0, 0)
        let palette = try Palette(file: nil, name: "Day")
        XCTAssertTrue(composer.shades(ink, palette).isEmpty)
        XCTAssertTrue(composer.key("p", modifiers: command | shift))
        XCTAssertEqual(composer.shades(ink, palette).map(\.range), [4 ..< 7])
        XCTAssertEqual(composer.shades(ink, palette).map(\.ink), [ink.faded(0.15)])
    }

    func testAStyleWithoutSelectionIsForTheNextWords() {
        let (composer, _) = composer(Updated_ChatTextInputState(string: "a "))
        _ = composer.key("i", modifiers: command)
        edit(composer) { $0.replace(with: "b") }
        edit(composer) { $0.replace(with: "c") }
        _ = composer.key("i", modifiers: command)
        edit(composer) { $0.replace(with: "d") }
        XCTAssertEqual(composer.input.string, "a bcd")
        XCTAssertEqual(composer.input.attributes, [.italic(2 ..< 4)])
    }

    func testKeysWithoutTheirModifiersStayWithTheField() {
        let (composer, _) = composer(Updated_ChatTextInputState(string: "one", selectionRange: 0 ..< 3))
        for (name, modifiers) in [("b", 0), ("x", command), ("m", command), ("c", command), ("left", 0)] as [(String, UInt32)] {
            XCTAssertFalse(composer.key(name, modifiers: modifiers), name)
        }
        XCTAssertEqual(composer.input.attributes, [])
    }

    func testALinkDoesNotGrowAtItsEnd() {
        let (composer, _) = composer(Updated_ChatTextInputState(string: "link", attributes: [.url(0 ..< 4, "https://telegram.org"), .bold(0 ..< 4)]))
        edit(composer) { $0.replace(with: "s") }
        XCTAssertEqual(Set(composer.input.attributes.map(\.weight)), [0, 6])
        XCTAssertEqual(composer.input.attributes.first { $0.weight == 6 }?.range, 0 ..< 4)
        XCTAssertEqual(composer.input.attributes.first { $0.weight == 0 }?.range, 0 ..< 5)
        edit(composer) {
            $0.place(2)
            $0.replace(with: "n")
        }
        XCTAssertEqual(composer.input.attributes.first { $0.weight == 6 }?.range, 0 ..< 5)
    }

    func testCompositionTakesTheStyleAndIsOneUndoStep() {
        let (composer, _) = composer(Updated_ChatTextInputState(string: "漢", attributes: [.bold(0 ..< 1)]))
        var native = LoomTextEdit("漢", multiline: true)
        native.mark(with: "じ")
        XCTAssertNil(composer.take(native))
        _ = composer.key("b", modifiers: command)
        native.mark(with: "字")
        XCTAssertNil(composer.take(native))
        native.unmark()
        XCTAssertNil(composer.take(native))
        XCTAssertEqual(composer.input.attributes, [.bold(0 ..< 2)])
        _ = composer.key("z", modifiers: 0)
        XCTAssertEqual(composer.input.string, "漢")
        XCTAssertFalse(composer.canUndo)
    }

    func testClearingRemovesEveryStyleOfTheSelection() {
        let (composer, _) = composer(Updated_ChatTextInputState(string: "abcd", attributes: [.bold(0 ..< 4), .url(1 ..< 3, "https://t.me")], selectionRange: 0 ..< 2))
        XCTAssertTrue(composer.key("n", modifiers: command | shift))
        XCTAssertEqual(composer.input.attributes, [.bold(2 ..< 4), .url(2 ..< 3, "https://t.me")])
    }

    func testAMessageKeepsItsEntitiesThroughAnEdit() {
        let entities = [MessageTextEntity(range: 0 ..< 3, type: .Bold), MessageTextEntity(range: 4 ..< 7, type: .TextUrl(url: "https://telegram.org")), MessageTextEntity(range: 8 ..< 13, type: .Spoiler)]
        let (composer, _) = composer(Updated_ChatTextInputState(string: "one two three", attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities))))
        edit(composer) {
            $0.place(0)
            $0.replace(with: "> ")
        }
        let shifted = entities.map { MessageTextEntity(range: ($0.range.lowerBound == 0 ? 0 : $0.range.lowerBound + 2) ..< $0.range.upperBound + 2, type: $0.type) }
        XCTAssertEqual(composer.input.formatted, ClientFormattedText(text: "> one two three", entities: shifted))
    }

    func testTheWindowWritesStyledTextForItsChat() throws {
        let run = try SampleApp(self)
        try run.tap("settings-close")
        try run.chat("Design Review")
        try run.settle("composer") { run.shows("draft") }
        try run.tap("draft")
        let window = try XCTUnwrap(run.app.window), composer = try XCTUnwrap(window.editors[ClientComposer.field] as? ClientComposer)
        run.type("Hi ")
        window.key("b", modifiers: command)
        run.type("all")
        XCTAssertEqual(composer.input, Updated_ChatTextInputState(string: "Hi all", attributes: [.bold(3 ..< 6)]))
        XCTAssertEqual(window.value("draft"), "Hi all")
        window.key("a", modifiers: command)
        window.key("i", modifiers: command)
        XCTAssertEqual(composer.input.attributes, [.bold(3 ..< 6), .italic(0 ..< 6)])
        window.key("z", modifiers: command)
        XCTAssertEqual(composer.input.attributes, [.bold(3 ..< 6)])
        window.key("z", modifiers: command)
        XCTAssertEqual(composer.input.string, "Hi ")
        XCTAssertEqual(window.value("draft"), "Hi ")
        try run.chat("Mira Lindqvist")
        try run.settle("empty composer") { window.value("draft") == "" }
        XCTAssertEqual(composer.input.string, "")
        try run.chat("Design Review")
        try run.settle("kept draft") { window.value("draft") == "Hi " }
        XCTAssertEqual(composer.input.string, "Hi ")
    }

    func testTheMenuOfTheFieldTurnsDatesOnForMessagesToPeople() throws {
        let before = ClientComposer.findsDates
        ClientComposer.findsDates = false
        defer { ClientComposer.findsDates = before }
        let run = try SampleApp(self), strings = run.app.strings
        try run.tap("settings-close")
        func toggle(from checked: Bool) throws {
            try run.tap("draft", button: 1)
            let window = try XCTUnwrap(run.app.window), opened = try XCTUnwrap(window.openMenu)
            XCTAssertTrue(opened.enabled.contains(.paste))
            let row = try XCTUnwrap(opened.rows.first { $0.command == .settings }).frame, center = CGPoint(x: row.midX, y: row.midY)
            window.down(center, button: 0, clicks: 1, modifiers: 0)
            window.up(center, button: 0, clicks: 1, modifiers: 0)
            XCTAssertNil(window.openMenu)
            let title = strings.localized("InputView.Settings.AutoDetectDates")
            try run.settle(title) { run.app.window?.value("menu").asList?.last?.fields?["title"]?.asString == title }
            XCTAssertEqual(run.app.window?.value("menu").asList?.last?.fields?["checked"], .bool(checked))
            try run.pick(title)
            XCTAssertEqual(ClientComposer.findsDates, !checked)
            try run.settle("closed menu") { run.app.window?.value("menu") == .null }
        }
        func send(_ text: String, to chat: String) throws -> [MessageTextEntity] {
            try run.chat(chat)
            try run.settle("composer") { run.shows("draft") && run.app.window?.value("draft") == "" }
            try run.tap("draft")
            run.type(text)
            try run.tap("send")
            var sent: Message?
            try run.settle("the sent message") {
                let peers = run.chats
                sent = self.first(run.account.postbox.transaction { transaction in
                    var found: Message?
                    for peer in peers {
                        for namespace in [Namespaces.Message.Cloud, Namespaces.Message.Local] {
                            transaction.withAllMessages(peerId: peer, namespace: namespace) { message in
                                if message.text == text { found = message }
                                return found == nil
                            }
                        }
                    }
                    return found
                }) ?? nil
                return sent != nil
            }
            return sent?.textEntitiesAttribute?.entities ?? []
        }
        func isDate(_ entity: MessageTextEntity) -> Bool { if case .FormattedDate = entity.type { true } else { false } }
        XCTAssertEqual(try send("off tomorrow at 18:30", to: "Mira Lindqvist"), [])
        try toggle(from: false)
        let found = try send("on tomorrow at 18:30", to: "Mira Lindqvist")
        XCTAssertEqual(found.map(\.range), [3 ..< 20])
        XCTAssertTrue(found.allSatisfy(isDate))
        XCTAssertEqual(try send("group tomorrow at 18:30", to: "Design Review"), [])
        try toggle(from: true)
        try run.tap("search", button: 1)
        XCTAssertEqual(run.app.window?.openMenu?.rows.contains { $0.command == .settings }, false)
    }

    func testRightToLeftParagraphsStartAtTheRightEdge() throws {
        let palette = try Palette(file: nil, name: "Day"), type = Typesetter(palette: palette, images: try Images(icons: nil, media: nil))
        let face = Face(family: Palette.system, size: 13, weight: 400)
        let block = type.block(Typesetter.Key(spans: [Span(text: "שלום\nabc\n123 مرحبا", face: face)], width: 300, limit: 0, editing: true))
        XCTAssertEqual((0..<block.lines).map(block.isRightToLeft), [true, false, true])
        XCTAssertEqual(block.lead(1, width: 300, align: .start), 0)
        XCTAssertEqual(block.lead(0, width: 300, align: .start), 300 - block.widths[0], accuracy: 0.5)
    }
}
