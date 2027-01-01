import XCTest
@testable import LoomCore
import LoomTelegram
@testable import LoomUI

final class RichEmojiButtonTests: InputRowTestCase {
    func testTheEmojiButtonStandsBesideTheFieldAndOpensThePickerThere() throws {
        var calls: [[Value]] = [], places: [CGRect?] = []
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.insertEmoji") { args, call in
            calls.append(args)
            places.append((call.origin as? LoomView)?.popoverLocation(args[1].text)?())
        }
        let view = try view("state text = \"abc\"\nVStack { RichInputRow(text: $text, id: \"note\", emoji: true); RichInputRow(text: $text, id: \"plain\") }")
        view.runtime.libraries = libraries
        view.trust = .app
        let window = makeTestWindow(showing: view)
        defer { closeTestWindow(window) }
        view.updateNow()
        let field = view.rect(of: try XCTUnwrap(fields(view).first)), button = try XCTUnwrap(view.element(id: "note.emoji")), frame = view.rect(of: button)
        XCTAssertEqual([frame.width, frame.height], [20, 20])
        XCTAssertEqual(frame.maxX, field.maxX + 28, accuracy: 0.5)
        XCTAssertEqual(frame.minY, field.minY - 3, accuracy: 0.5)
        XCTAssertLessThanOrEqual(frame.maxX, view.bounds.width)
        XCTAssertEqual([button.style.image, button.style.accessibilityRole, button.style.accessibilityLabel], ["theme:Icon_CustomEmoji_Small:grayIcon", "button", "VoiceOver.Common.Emoji"])
        XCTAssertEqual(button.style.pressScale, 1.03)
        XCTAssertTrue(button.style.declinesFocus)
        XCTAssertNil(view.nativeView(for: button))
        XCTAssertNil(view.element(id: "plain.emoji"))
        sendClick(view, CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertEqual(calls, [[.string("note"), .string("note.emoji"), .bool(true)]])
        XCTAssertEqual(places, [frame])
    }
}
