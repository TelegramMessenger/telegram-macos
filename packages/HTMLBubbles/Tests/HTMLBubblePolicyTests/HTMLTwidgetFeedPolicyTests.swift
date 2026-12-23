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

    func testPrefetchWindowUsesFarthestEdgeAndClampsRowRange() {
        let viewport = CGRect(x: 0, y: 120, width: 40, height: 100)
        let requested = CGRect(x: 0, y: 100, width: 40, height: 160)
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

    func testEmptyAndMissingRangesProduceNoSlots() {
        for range in [NSRange(location: NSNotFound, length: 3), NSRange(location: 1, length: 0), NSRange(location: 6, length: 1)] {
            XCTAssertTrue(HTMLTwidgetFeedWindow.rows(in: .zero, viewport: .zero, count: 6) { _ in range }.isEmpty)
        }
        XCTAssertTrue(HTMLTwidgetFeedWindow.rows(in: .zero, viewport: .zero, count: 0) { _ in
            XCTFail("Should not query an empty history")
            return NSRange(location: 0, length: 0)
        }.isEmpty)
    }
}
