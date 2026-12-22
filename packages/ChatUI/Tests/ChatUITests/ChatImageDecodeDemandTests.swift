import PlatformServices
import XCTest
@testable import ChatUI

final class ChatImageDecodeDemandTests: XCTestCase {
    private final class FakeWindow {}

    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private var trace: [String] = []
    private let first = FakeWindow()
    private let second = FakeWindow()

    override func setUp() {
        super.setUp()
        previous = Platform.current
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        trace = []
        for window in [first, second] {
            windows.update(window) { $0 = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true) }
        }
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    private func makeDemand() -> ChatImageDecodeDemand {
        ChatImageDecodeDemand { [unowned self] in
            trace.append("acquire")
            return { [unowned self] in trace.append("release") }
        }
    }

    private func transitions(_ change: () -> Void) -> [String] {
        trace = []
        change()
        return trace
    }

    func testDemandFollowsOnlyTheVisibilityOfAShownWindow() {
        let demand = makeDemand()
        XCTAssertEqual(transitions { demand.setVisible(true, in: first) }, ["acquire"])
        XCTAssertEqual(transitions { demand.setVisible(true, in: first) }, [])
        XCTAssertEqual(transitions { windows.update(first) { $0.isKey = false } }, [])
        XCTAssertEqual(transitions { windows.update(first) { $0.isMinimized = true; $0.isVisible = false } }, ["release"])
        XCTAssertEqual(transitions { windows.update(first) { $0.isMinimized = false } }, [])
        XCTAssertEqual(transitions { windows.update(first) { $0.isVisible = true } }, ["acquire"])
        XCTAssertEqual(transitions { windows.update(first) { $0.isVisible = false } }, ["release"])
        XCTAssertEqual(transitions { windows.update(first) { $0.isVisible = true } }, ["acquire"])
        XCTAssertEqual(transitions { demand.setVisible(false, in: nil) }, ["release"])
        XCTAssertEqual(transitions { demand.setVisible(false, in: nil) }, [])
        XCTAssertEqual(windows.observationCount, 0)
    }

    func testMovingToAnotherWindowDropsTheOldOne() {
        let demand = makeDemand()
        demand.setVisible(true, in: first)
        windows.update(second) { $0.isVisible = false }
        XCTAssertEqual(transitions { demand.setVisible(true, in: second) }, ["release"])
        XCTAssertGreaterThan(windows.observationCount(of: second), 0)
        XCTAssertEqual(windows.observationCount(of: first), 0)
        XCTAssertEqual(transitions {
            windows.update(first) { $0.isVisible = false }
            windows.update(first) { $0.isVisible = true }
            windows.close(first)
        }, [])
        XCTAssertEqual(transitions { windows.update(second) { $0.isVisible = true } }, ["acquire"])
    }

    func testClosingReleasesDemandUntilTheChatIsShownAgain() {
        let demand = makeDemand()
        demand.setVisible(true, in: first)
        XCTAssertEqual(transitions { windows.close(first) }, ["release"])
        XCTAssertEqual(windows.observationCount, 0)
        XCTAssertEqual(transitions { windows.update(first) { $0.isVisible = true; $0.isOrderedIn = true } }, [])
        XCTAssertEqual(transitions { demand.setVisible(true, in: first) }, ["acquire"])
    }

    func testHidingTheApplicationIsSeparateFromTheWindow() {
        let demand = makeDemand()
        demand.setVisible(true, in: first)
        func post(_ event: PlatformApplicationEvent) {
            NotificationCenter.default.post(name: Platform.current.application.notification(event), object: nil)
        }
        XCTAssertEqual(transitions { windows.applicationIsHidden = true; post(.didHide) }, ["release"])
        XCTAssertEqual(transitions { windows.applicationIsHidden = false; post(.didUnhide) }, ["acquire"])
        demand.setVisible(false, in: nil)
        XCTAssertEqual(transitions { post(.didHide); post(.didUnhide) }, [])
    }

    func testAMissingWindowOrAReleasedChatHoldsNothing() {
        var demand: ChatImageDecodeDemand? = makeDemand()
        XCTAssertEqual(transitions { demand?.setVisible(true, in: nil) }, [])
        XCTAssertEqual(windows.observationCount, 0)
        demand?.setVisible(true, in: first)
        XCTAssertEqual(transitions { demand = nil }, ["release"])
        XCTAssertEqual(windows.observationCount, 0)
    }
}
