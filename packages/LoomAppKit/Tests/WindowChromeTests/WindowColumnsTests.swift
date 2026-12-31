import LoomApp; import LoomUI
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

    func testTheFieldWithTheKeyboardHasItAgainAfterANarrowWindow() {
        #if canImport(AppKit)
        let window = NSWindow(contentRect: split.view.frame, styleMask: [], backing: .buffered, defer: false)
        #else
        let window = LoomPlatformWindow(size: split.view.frame.size)
        #endif
        window.contentView?.addSubview(split.view)
        columns.holdsKeyboard = { [unowned window] in (window.focusTarget as? LoomPlatformView)?.isDescendant(of: $0) == true }
        start()
        content.push(LoomScreenHost(frame: .zero))
        let outside = LoomScreenHost(frame: .zero).view
        split.view.superview?.addSubview(outside)
        for (atOnce, later) in [(false, false), (true, false), (false, true)] {
            window.makeFirstResponder(list.view)
            for width in [500, 1000] as [CGFloat] {
                split.setFrameSize(CGSize(width: width, height: 600))
                if atOnce && width == 500 { window.makeFirstResponder(outside) }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
                if later && width == 500 { window.makeFirstResponder(outside) }
            }
            XCTAssertTrue(window.focusTarget === (atOnce || later ? outside : list.view))
        }
    }

    func testTheDividerSavesAWidthThatLeavesRoomForTheContent() {
        start()
        for (x, saved, narrow) in [(420.4, 420, false), (900, 620, false), (100, 300, true), (500, 300, false)] as [(CGFloat, CGFloat, Bool)] {
            split.view.onEmit?("grab", [.double(0), .double(0), .double(5), .double(100)])
            split.view.onEmit?("drag", [.double(Double(x - list.view.frame.maxX)), .double(0)])
            split.view.onEmit?("release", [])
            if narrow { columns.resizeList() }
            split.layout()
            XCTAssertEqual(width, saved)
            XCTAssertEqual(split.state, narrow ? .minimisize : .dual)
            XCTAssertEqual(isNarrow, narrow)
            XCTAssertEqual(list.view.frame.width, narrow ? 90 : saved)
        }
    }

    func testANarrowListIsRememberedForTheNextStart() {
        isNarrow = true
        start()
        XCTAssertEqual(split.state, .minimisize)
        XCTAssertEqual(list.view.frame.width, 90)
    }
}
