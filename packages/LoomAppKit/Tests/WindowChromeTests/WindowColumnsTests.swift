import LoomUI
@testable import WindowChrome
import XCTest

final class WindowColumnsTests: XCTestCase {
    private var width: CGFloat = 340, isNarrow = false, states: [LoomSplitState] = []
    private let list = LoomScreenHost(frame: .zero), empty = LoomScreenHost(frame: .zero)
    private lazy var content = LoomNavigationHost(LoomScreenHost(frame: .zero), nil)
    private lazy var columns = WindowColumns(frame: CGRect(x: 0, y: 0, width: 1000, height: 600), list: { [list] in list }, content: content, settings: .init(
        width: { [unowned self] in width }, setWidth: { [unowned self] in width = $0 }, isNarrow: { [unowned self] in isNarrow }, setNarrow: { [unowned self] in isNarrow = $0 }), cursor: { _ in nil })
    private var split: LoomSplit { columns.split }

    private func start() {
        columns.emptyPage = { [empty] in empty }
        columns.didChange = { [unowned self] in states.append($0) }
        columns.start()
        split.layout()
    }

    func testTheListOpensAtItsSavedWidthBesideTheContent() {
        start()
        XCTAssertEqual(states, [.dual])
        XCTAssertTrue(split.contains(pane: list) && split.contains(pane: content) && content.empty === empty)
        XCTAssertEqual(list.view.frame.width, 340)
    }

    func testANarrowWindowKeepsTheContentAndTheListBecomesItsEmptyPage() {
        start()
        split.setFrameSize(CGSize(width: 500, height: 600))
        XCTAssertEqual(split.state, .single)
        XCTAssertFalse(split.contains(pane: list))
        XCTAssertTrue(content.empty === list)
        XCTAssertFalse(isNarrow)
        split.setFrameSize(CGSize(width: 1000, height: 600))
        XCTAssertEqual(states, [.dual, .single, .dual])
        XCTAssertTrue(split.contains(pane: list) && content.empty === empty)
    }

    func testTheDividerSavesAWidthThatLeavesRoomForTheContent() {
        start()
        for (point, expected) in [(420.4, 420), (100, 300), (900, 620)] as [(CGFloat, CGFloat)] {
            columns.splitViewShouldResize(at: CGPoint(x: point, y: 0))
            XCTAssertEqual(width, expected)
        }
        split.needMinimisize()
        split.layout()
        XCTAssertTrue(isNarrow)
        XCTAssertEqual(list.view.frame.width, 90)
        columns.splitViewShouldResize(at: CGPoint(x: 500, y: 0))
        XCTAssertEqual(width, 620)
    }

    func testANarrowListIsRememberedForTheNextStart() {
        isNarrow = true
        start()
        XCTAssertEqual(split.state, .minimisize)
        XCTAssertEqual(list.view.frame.width, 90)
    }
}
