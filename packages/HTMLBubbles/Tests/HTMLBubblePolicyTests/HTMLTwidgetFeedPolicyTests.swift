import Foundation
import XCTest
@testable import HTMLBubblePolicy

final class HTMLTwidgetFeedPolicyTests: XCTestCase {
    private protocol Host: AnyObject {
        var parent: Host? { get }
        var isScroll: Bool { get }
        var owner: Owner? { get }
    }

    private final class Owner {}

    private final class Node: Host {
        let parent: Host?
        let isScroll: Bool
        let owner: Owner?

        init(_ parent: Host? = nil, scroll: Bool = false, owner: Owner? = nil) {
            self.parent = parent
            self.isScroll = scroll
            self.owner = owner
        }
    }

    private final class Weak {
        weak var value: AnyObject?
    }

    private let index = HTMLFeedHistoryIndex()

    private func resolve(_ leaf: Host, fallback: (Host) -> Owner? = { _ in nil }) -> Owner? {
        index.history(of: leaf, parent: { $0.parent }, owner: { $0.owner }, isScrollBoundary: { $0.isScroll }, fallback: fallback)
    }

    func testDirectAnchorWorksBeforeMountAndCanBeReplaced() {
        let leaf = Node(), first = Owner(), second = Owner()
        index.anchor(first, at: leaf)
        XCTAssertTrue(resolve(leaf) === first)
        index.anchor(second, at: leaf)
        XCTAssertTrue(resolve(leaf) === second)
    }

    func testNearestAncestorWinsWithOwnerBeforeAnchorAtThatAncestor() {
        let far = Owner(), near = Owner(), direct = Owner()
        let outer = Node(owner: far), inner = Node(outer, owner: direct), leaf = Node(inner)
        index.anchor(near, at: inner)
        XCTAssertTrue(resolve(leaf) === direct)
        let anchored = Node(outer)
        index.anchor(near, at: anchored)
        XCTAssertTrue(resolve(Node(anchored)) === near)
    }

    func testChecksBoundaryItselfButNeverAnOuterAnchor() {
        let far = Owner(), boundaryOwner = Owner()
        let outer = Node(), boundary = Node(outer, scroll: true), leaf = Node(Node(boundary))
        index.anchor(far, at: outer)
        XCTAssertNil(resolve(leaf))
        index.anchor(boundaryOwner, at: boundary)
        XCTAssertTrue(resolve(leaf) === boundaryOwner)
    }

    func testFallbackReceivesOriginalHostNotScrollBoundary() {
        let chat = Owner(), boundary = Node(scroll: true), leaf = Node(boundary)
        var calls = 0
        XCTAssertTrue(resolve(leaf) { host in
            calls += 1
            XCTAssertTrue(host === leaf)
            return chat
        } === chat)
        XCTAssertEqual(calls, 1)
        index.anchor(chat, at: leaf)
        _ = resolve(leaf) { _ in XCTFail("Unnecessary fallback"); return nil }
    }

    func testAnchorsRetainNeitherHostNorHistory() {
        let leaf = Node()
        let weakHistory = Weak()
        do {
            let history = Owner()
            weakHistory.value = history
            index.anchor(history, at: leaf)
        }
        XCTAssertNil(weakHistory.value)
        XCTAssertNil(resolve(leaf))
        let weakAnchor = Weak(), owner = Owner()
        do {
            let anchor = Node()
            weakAnchor.value = anchor
            index.anchor(owner, at: anchor)
        }
        XCTAssertNil(weakAnchor.value)
        withExtendedLifetime(owner) {}
    }

    private func rect(x: CGFloat = 0, y: CGFloat, width: CGFloat = 40, height: CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: width, height: height))
    }

    func testPrefetchWindowUsesFarthestEdgeAndClampsRowRange() {
        let viewport = rect(y: 120, height: 100)
        let requested = rect(y: 100, height: 160)
        let rows = HTMLTwidgetFeedWindow.rows(in: requested, viewport: viewport, count: 6) { inset in
            XCTAssertEqual(inset, 40)
            return NSRange(location: 2, length: 10)
        }
        XCTAssertEqual(rows, 2..<6)
        XCTAssertEqual(HTMLTwidgetFeedWindow.rows(in: viewport, viewport: viewport, count: 6) { inset in
            XCTAssertEqual(inset, 0)
            return NSRange(location: 1, length: Int.max)
        }, 1..<6)
    }

    func testSlotRectRejectsZeroAndNullButKeepsReversedExtents() {
        for missing in [rect(y: 0, width: 0, height: 5), rect(y: 0, height: 0),
                        rect(x: .infinity, y: 1, height: 5), rect(y: .infinity, height: 5)] {
            XCTAssertNil(HTMLTwidgetFeedWindow.slotRect(missing))
        }
        let reversed = rect(y: 13, width: -2, height: -8)
        let retained = HTMLTwidgetFeedWindow.slotRect(reversed)
        XCTAssertEqual(retained?.origin.y, 13)
        XCTAssertEqual(retained?.size.width, -2)
        XCTAssertEqual(retained?.size.height, -8)
    }

    func testPrefetchWindowHandlesReversedZeroNullAndInfiniteRects() {
        let viewport = rect(y: 120, height: 100)
        let zero = rect(y: 0, width: 0, height: 0)
        let null = rect(x: .infinity, y: .infinity, width: 0, height: 0)
        let limit = CGFloat.greatestFiniteMagnitude
        let infinite = rect(x: -limit / 2, y: -limit / 2, width: limit, height: limit)
        let cases: [(CGRect, CGRect, CGFloat)] = [
            (rect(y: 220, height: -100), rect(y: 260, height: -160), 40),
            (viewport, zero, 120), (zero, viewport, 220),
            (viewport, null, .infinity), (null, null, 0),
            (viewport, infinite, limit / 2), (infinite, viewport, 0),
        ]
        for (visible, requested, expected) in cases {
            XCTAssertEqual(HTMLTwidgetFeedWindow.rows(in: requested, viewport: visible, count: 1) { inset in
                XCTAssertEqual(inset, expected)
                return NSRange(location: 0, length: 1)
            }, 0..<1)
        }
    }

    func testEmptyAndMissingRangesProduceNoSlots() {
        let empty = rect(y: 0, width: 0, height: 0)
        for range in [NSRange(location: NSNotFound, length: 3), NSRange(location: 1, length: 0), NSRange(location: 6, length: 1)] {
            XCTAssertTrue(HTMLTwidgetFeedWindow.rows(in: empty, viewport: empty, count: 6) { _ in range }.isEmpty)
        }
        XCTAssertTrue(HTMLTwidgetFeedWindow.rows(in: empty, viewport: empty, count: 0) { _ in
            XCTFail("Should not query an empty history")
            return NSRange(location: 0, length: 0)
        }.isEmpty)
    }
}
