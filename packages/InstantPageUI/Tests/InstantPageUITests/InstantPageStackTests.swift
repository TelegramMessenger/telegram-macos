import XCTest
import Postbox
import SwiftSignalKit
@testable import InstantPageUI

final class InstantPageStackTests: XCTestCase {
    private final class Log {
        var events: [String] = []
    }

    private final class FakeArticle: InstantPageStackArticle {
        let number: Int64

        init(_ number: Int64) {
            self.number = number
        }

        var stackIdentifier: String { "0:\(number)" }
        var stackWebPageId: MediaId { MediaId(namespace: 0, id: number) }
        var stackWindowTitle: String { "Window \(number)" }
        var websiteName: String? { "Site \(number)" }
        var stackURL: String? { "https://example.com/\(number)" }
        var stackIsScrolled: Bool { false }
        var stackProgress: Signal<CGFloat, NoError> { .single(0) }
        func stackObserveScroll(_ handler: ((Bool) -> Void)?) {}
    }

    private final class FakeController: InstantPageStackController {
        let name: String
        let log: Log
        var inWindow = true
        let view = NSView()

        init(_ name: String, _ log: Log) {
            self.name = name
            self.log = log
        }

        var stackReady: Signal<Bool, NoError> { .single(true) }
        var stackHostedView: NSView { view }
        var stackIsInWindow: Bool { inWindow }
        func stackPrepare(size: NSSize) {}
        func stackWillAppear(_ animated: Bool) { log.events.append("\(name).willAppear") }
        func stackDidAppear(_ animated: Bool) { log.events.append("\(name).didAppear") }
        func stackWillDisappear(_ animated: Bool) { log.events.append("\(name).willDisappear") }
        func stackDidDisappear(_ animated: Bool) { log.events.append("\(name).didDisappear") }
        func stackRemoved() { log.events.append("\(name).removed") }
        func stackBecomeFirstResponder() { log.events.append("\(name).responder") }
    }

    private struct Harness {
        let stack: InstantPageStack
        let log: Log
        let published: Box
    }

    private final class Box {
        var pages: [[String]] = []
        var disposable: Disposable?

        deinit {
            disposable?.dispose()
        }
    }

    private func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
    }

    private func makePage(_ number: Int64, _ log: Log) -> InstantPageStack.Page {
        InstantPageStack.Page(article: FakeArticle(number), controller: FakeController("c\(number)", log))
    }

    private func harness(slide: TimeInterval = 0.2, fallback: TimeInterval = 0.05) -> Harness {
        let log = Log()
        let root = makePage(1, log)
        let stack = InstantPageStack(root: root.article, controller: root.controller, values: [:], slideDuration: slide, renderFallback: fallback)
        let box = Box()
        box.disposable = stack.pages.get().start(next: { value in
            guard case let .list(records) = value else { return }
            box.pages.append(records.compactMap { record in
                guard case let .record(fields) = record, let key = fields["key"]?.asString, let side = fields["side"]?.asInt else { return nil }
                return "\(key):\(side)"
            })
        })
        stack.start(observing: nil)
        stack.viewWillAppear(false)
        stack.viewDidAppear(false)
        return Harness(stack: stack, log: log, published: box)
    }

    func testInitialAppearanceReportsWillThenDid() {
        let h = harness()
        XCTAssertEqual(h.log.events, ["c1.willAppear", "c1.didAppear"])
    }

    func testPushRunsWillThenDidInBetaOrder() {
        let h = harness()
        h.log.events.removeAll()
        h.stack.push(makePage(2, h.log))
        spin(0.1)
        XCTAssertEqual(h.log.events, ["c1.willDisappear", "c2.willAppear"])
        spin(0.5)
        XCTAssertEqual(h.log.events, ["c1.willDisappear", "c2.willAppear", "c1.didDisappear", "c2.didAppear", "c2.responder"])
        XCTAssertTrue(h.stack.canBack)
    }

    func testOnlyTheTopPageIsMountedWhenSettled() {
        let h = harness()
        let before = h.published.pages.count
        h.stack.push(makePage(2, h.log))
        spin(0.7)
        let sequence = Array(h.published.pages.dropFirst(before))
        XCTAssertEqual(sequence, [["p1:0", "p2:2"], ["p1:1", "p2:0"], ["p2:0"]])
        let afterPush = h.published.pages.count
        h.stack.back()
        spin(0.7)
        XCTAssertEqual(Array(h.published.pages.dropFirst(afterPush)), [["p1:1", "p2:0"], ["p1:0", "p2:2"], ["p1:0"]])
    }

    func testRenderFallbackMovesThePagesWithoutARenderCallback() {
        let h = harness(slide: 1.0, fallback: 0.1)
        h.stack.isRenderIdle = { false }
        h.stack.push(makePage(2, h.log))
        spin(0.03)
        XCTAssertEqual(h.published.pages.last, ["p1:0", "p2:2"])
        h.stack.rendered()
        XCTAssertEqual(h.published.pages.last, ["p1:0", "p2:2"])
        spin(0.4)
        XCTAssertEqual(h.published.pages.last, ["p1:1", "p2:0"])
    }

    func testRenderCallbackMovesThePagesBeforeTheFallback() {
        let h = harness(slide: 1.0, fallback: 10)
        h.stack.push(makePage(2, h.log))
        spin(0.03)
        XCTAssertEqual(h.published.pages.last, ["p1:0", "p2:2"])
        h.stack.rendered()
        XCTAssertEqual(h.published.pages.last, ["p1:1", "p2:0"])
    }

    func testOperationsDuringATransitionAreQueuedUntilItSettles() {
        let h = harness(slide: 0.4)
        h.stack.push(makePage(2, h.log))
        spin(0.1)
        h.log.events.removeAll()
        h.stack.push(makePage(3, h.log))
        spin(0.05)
        XCTAssertFalse(h.log.events.contains("c3.willAppear"))
        XCTAssertEqual(h.stack.stack.count, 2)
        spin(0.9)
        XCTAssertEqual(h.stack.stack.count, 3)
        let didAppear = h.log.events.firstIndex(of: "c2.didAppear")
        let nextWill = h.log.events.firstIndex(of: "c3.willAppear")
        XCTAssertNotNil(didAppear)
        XCTAssertNotNil(nextWill)
        if let didAppear, let nextWill {
            XCTAssertLessThan(didAppear, nextWill)
        }
    }

    func testPushingAnExistingPageMovesItToTheTopWithANewKey() {
        let h = harness()
        let root = h.stack.stack[0]
        let oldKey = root.key
        h.stack.push(makePage(2, h.log))
        spin(0.7)
        h.stack.push(root)
        spin(0.7)
        XCTAssertEqual(h.stack.stack.map { $0.article.stackIdentifier }, ["0:2", "0:1"])
        XCTAssertNotEqual(root.key, oldKey)
        XCTAssertEqual(h.published.pages.last, ["\(root.key):0"])
    }

    func testPopReleasesThePageAfterTheSlide() {
        let h = harness()
        weak var weakController: AnyObject?
        autoreleasepool {
            let page = makePage(2, h.log)
            weakController = page.controller
            h.stack.push(page)
        }
        spin(0.7)
        XCTAssertNotNil(weakController)
        h.stack.back()
        spin(0.08)
        XCTAssertNotNil(weakController)
        spin(0.7)
        XCTAssertNil(weakController)
        XCTAssertEqual(h.published.pages.last, ["p1:0"])
        XCTAssertTrue(h.log.events.contains("c2.removed"))
    }

    func testDidAppearWaitsUntilThePageIsInAWindow() {
        let log = Log()
        let root = makePage(1, log)
        (root.controller as? FakeController)?.inWindow = false
        let stack = InstantPageStack(root: root.article, controller: root.controller, values: [:])
        stack.start(observing: nil)
        stack.viewWillAppear(false)
        stack.viewDidAppear(false)
        XCTAssertEqual(log.events, ["c1.willAppear"])
        (root.controller as? FakeController)?.inWindow = true
        stack.rendered()
        XCTAssertEqual(log.events, ["c1.willAppear", "c1.didAppear"])
    }
}
