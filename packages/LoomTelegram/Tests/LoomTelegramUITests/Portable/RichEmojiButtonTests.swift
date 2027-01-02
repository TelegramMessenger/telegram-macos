import XCTest
@testable import LoomCore
@testable import LoomUI

final class RichEmojiButtonTests: InputRowTestCase {
    func testTheEmojiButtonStandsBesideTheFieldAndOpensThePickerThere() throws {
        let view = try view("""
        state text = "abc"
        state asked = []
        on richEmoji(field, anchor) { asked = asked + [field, anchor] }
        VStack { RichInputRow(text: $text, id: "note", emoji: true); RichInputRow(text: $text, id: "plain") }
        """)
        let window = makeTestWindow(showing: view)
        defer { closeTestWindow(window) }
        view.updateNow()
        let field = view.rect(of: try XCTUnwrap(fields(view).first)), button = try XCTUnwrap(view.element(withId: "note.emoji")), frame = view.rect(of: button)
        XCTAssertEqual([frame.width, frame.height], [20, 20])
        XCTAssertEqual(frame.maxX, field.maxX + 28, accuracy: 0.5)
        XCTAssertEqual(frame.minY, field.minY - 3, accuracy: 0.5)
        XCTAssertLessThanOrEqual(frame.maxX, view.bounds.width)
        var images: [String] = []
        button.forEachDescendant { if !$0.style.image.isEmpty { images.append($0.style.image) } }
        XCTAssertEqual(images + [button.style.accessibilityRole, button.style.accessibilityLabel], ["theme:Icon_CustomEmoji_Small:grayIcon", "button", "VoiceOver.Common.Emoji"])
        XCTAssertEqual(button.style.pressScale, 1.03)
        XCTAssertTrue(button.style.declinesFocus)
        XCTAssertNil(view.nativeView(id: button.style.id))
        XCTAssertNil(view.element(withId: "plain.emoji"))
        sendClick(view, CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertEqual(view.runtime.value(of: "asked"), .list([.string("note"), .string("note.emoji")]))
        XCTAssertEqual(view.popoverLocation("note.emoji")?(), frame)
    }

    func testTheEmojiButtonDoesNotMakeAShortFieldTaller() throws {
        let view = try view("""
        VStack(spacing: 0) {
            CountedRichField(value: "abc", id: "note", limit: 10, emoji: true) { Rect().frame(height: 16).fillWidth() }
            Rect().frame(height: 16).id("next")
        }
        """)
        view.updateNow()
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(withId: "next"))).minY - view.rect(of: try XCTUnwrap(view.element(withId: "note.emoji"))).minY, 19, accuracy: 0.5)
    }
}
