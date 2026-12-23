import Colors
import Foundation
import InlineStickerLayer
import InputTextView
import InputView
import LoomCore; import LoomUI
import SwiftSignalKit
import XCTest

final class ChatTextLinkHoverTests: XCTestCase {
    private var started: [String] = []
    private var disposed = 0

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        started = []
        disposed = 0
    }

    private func makeLabel() -> TelegramTextLayout {
        let string = NSMutableAttributedString(attributedString: .initialize(string: "First link Next link", color: .black, font: .systemFont(ofSize: 14)))
        string.add(link: "first", for: NSRange(location: 0, length: 10), color: .black)
        string.add(link: "next", for: NSRange(location: 11, length: 9), color: .black)
        let interactions = TextViewInteractions()
        interactions.longHoverOnLink = { [unowned self] link, _ in
            started.append(link as? String ?? "")
            return ActionDisposable { [unowned self] in disposed += 1 }
        }
        return TelegramTextLayout(string, width: 300).selectable(interactions: interactions)
    }

    private func wait(_ seconds: TimeInterval) {
        let passed = expectation(description: "time passed")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { passed.fulfill() }
        wait(for: [passed], timeout: seconds + 3)
    }

    private func move(_ hover: ChatTextLinkHover, over part: String, in label: TelegramTextLayout, view: LoomView, isCurrent: @escaping () -> Bool = { true }) {
        let range = part == "first" ? NSRange(location: 0, length: 10) : NSRange(location: 11, length: 9)
        hover.begin(link: part, range: range, in: label, over: view, isCurrent: isCurrent)
    }

    func testThePreviewStartsOnceAndEndsWhenThePointerLeavesTheLink() {
        let hover = ChatTextLinkHover(), label = makeLabel(), view = LoomView(document: Document(nodes: [.init(kind: .spacer)]), frame: .zero)
        move(hover, over: "first", in: label, view: view)
        wait(1.2)
        XCTAssertEqual(started, ["first"])
        for _ in 0 ..< 20 { move(hover, over: "first", in: label, view: view) }
        wait(1.2)
        XCTAssertEqual(started, ["first"])
        XCTAssertEqual(disposed, 0)
        move(hover, over: "next", in: label, view: view)
        XCTAssertEqual(disposed, 1)
        wait(1.2)
        XCTAssertEqual(started, ["first", "next"])
        hover.cancel()
        XCTAssertEqual(disposed, 2)
        move(hover, over: "next", in: label, view: view)
        wait(1.2)
        XCTAssertEqual(started, ["first", "next", "next"])
    }

    func testALeftOrReplacedLinkNeverOpensItsPreview() {
        let hover = ChatTextLinkHover(), label = makeLabel(), view = LoomView(document: Document(nodes: [.init(kind: .spacer)]), frame: .zero)
        move(hover, over: "first", in: label, view: view)
        hover.cancel()
        var isShown = true
        let other = ChatTextLinkHover()
        move(other, over: "first", in: label, view: view, isCurrent: { isShown })
        isShown = false
        wait(1.2)
        XCTAssertEqual(started, [])
    }
}
