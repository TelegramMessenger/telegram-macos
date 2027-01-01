import XCTest
import LoomCompiler
@testable import LoomCore
import LoomTelegram
@testable import LoomUI

final class RichEmojiButtonTests: InputRowTestCase {
    private var window: TestWindow?
    private var calls: [[Value]] = []
    private var places: [CGRect] = []

    override func tearDown() {
        window.map { closeTestWindow($0) }
        window = nil
        super.tearDown()
    }

    private func page(emoji: Bool = true) throws -> LoomView {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.insertEmoji") { [weak self] args, call in
            self?.calls.append(args)
            if let rect = (call.origin as? LoomView)?.popoverLocation(args[1].text)?() { self?.places.append(rect) }
        }
        let source = """
        state text = "abc"
        VStack { RichInputRow(text: $text, id: "note", limit: 64, counter: true, emoji: \(emoji)) }
        """
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let view = LoomView(document: document, context: plainContext(), frame: CGRect(x: 0, y: 0, width: 300, height: 200), trust: .app)
        view.runtime.libraries = libraries
        window = makeTestWindow(showing: view)
        view.updateNow()
        return view
    }

    func testTheEmojiButtonStandsBesideTheFieldAndOpensThePickerThere() throws {
        let view = try page()
        let field = view.rect(of: try XCTUnwrap(fields(view).first))
        let button = try XCTUnwrap(view.element(id: "note.emoji"))
        let frame = view.rect(of: button)
        XCTAssertEqual(frame.size, CGSize(width: 20, height: 20))
        XCTAssertEqual(frame.maxX, field.maxX + 28, accuracy: 0.5)
        XCTAssertEqual(frame.minY, field.minY - 3, accuracy: 0.5)
        XCTAssertLessThanOrEqual(frame.maxX, view.bounds.width)
        XCTAssertEqual(button.style.image, "theme:Icon_CustomEmoji_Small:grayIcon")
        XCTAssertEqual(button.style.pressScale, 1.03)
        XCTAssertEqual(button.style.accessibilityRole, "button")
        XCTAssertEqual(button.style.accessibilityLabel, "VoiceOver.Common.Emoji")
        XCTAssertTrue(button.style.declinesFocus)
        XCTAssertTrue(view.interactiveElement(at: CGPoint(x: frame.midX, y: frame.midY)) === button)
        XCTAssertTrue(calls.isEmpty)

        sendClick(view, CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertEqual(calls, [[.string("note"), .string("note.emoji"), .bool(true)]])
        XCTAssertEqual(places, [frame])
    }

    func testAFieldWithoutEmojiHasNoButton() throws {
        let view = try page(emoji: false)
        XCTAssertNil(view.element(id: "note.emoji"))
    }
}
