import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class RightToLeftCutoutTests: XCTestCase {
    private func root(_ source: String, rightToLeft: Bool) throws -> LoomRuntime {
        let document = try LoomCompiler.compile("ZStack(alignment: .topLeading) { \(source) }", prelude: LoomPrelude.telegram)
        let runtime = LoomRuntime(document: document)
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.rightToLeft = rightToLeft
        engine.layout(runtime.root, in: CGSize(width: 200, height: 100))
        return runtime
    }

    private func cutouts(_ runtime: LoomRuntime) -> [Element] {
        var found: [Element] = []
        runtime.root.forEachDescendant { if case let .record(mask) = $0.style.mask, mask["path"]?.asString != nil { found.append($0) } }
        return found
    }

    private func isMirrored(_ element: Element) -> Bool {
        sequence(first: element, next: \.parent).reduce(false) { $0 != $1.style.flipsForRightToLeft }
    }

    private func check(_ source: String, count: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        for rightToLeft in [false, true] {
            let runtime = try root(source, rightToLeft: rightToLeft), found = cutouts(runtime)
            XCTAssertEqual(found.count, count, file: file, line: line)
            for cutout in found { XCTAssertEqual(isMirrored(cutout), rightToLeft, "the hole", file: file, line: line) }
            runtime.root.forEachDescendant { if $0.children.isEmpty { XCTAssertFalse(isMirrored($0), "the picture", file: file, line: line) } }
        }
    }

    func testStackedAvatarsKeepTheHoleAtTheirNeighbor() throws {
        try check(#"AvatarStack(images: ["a", "b", "c"], size: 35, step: 15, cut: 15)"#, count: 2)
        try check(#"MenuAvatars(images: ["a", "b", ""])"#, count: 2)
        try check(#"StorySeenAvatars(seen: ["a", "b", "c"])"#, count: 2)
    }

    func testAPendingPaymentKeepsTheHoleAtItsBadge() throws {
        try check(#"TransactionAvatar(image: "a", pending: true)"#, count: 1)
        try check(#"TransactionAvatar(image: "a")"#, count: 0)
    }

    func testNameColorsKeepTheHoleAtTheirNeighbor() throws {
        let color = ##"["main": "#ff0000", "secondary": "#00ff00", "tertiary": "#0000ff"]"##
        for rightToLeft in [false, true] {
            let found = try cutouts(root("PeerColorsStrip(colors: [\(color), \(color)])", rightToLeft: rightToLeft))
            XCTAssertEqual(found.map(isMirrored), [rightToLeft])
        }
        try check(#"OverlappingPeerColor { Rect().frame(width: 24, height: 24) }"#, count: 1)
    }

    func testAvatarsInAPartThatStaysLeftToRightKeepTheirHole() throws {
        let runtime = try root(#"ZStack { AvatarStack(images: ["a", "b"], size: 35, step: 15, cut: 15) }.layoutDirection(.leftToRight)"#, rightToLeft: true)
        let found = cutouts(runtime)
        XCTAssertEqual(found.count, 1)
        XCTAssertFalse(isMirrored(found[0]))
    }

    func testThePlateOfATopicIsMirroredOnce() throws {
        let source = "ChatListTopicChip(lines: [[0, 60, 21], [16, 180, 21]], width: 180, height: 37).flipsForRightToLeft()"
        for rightToLeft in [false, true] {
            let runtime = try root(source, rightToLeft: rightToLeft)
            var short: [Element] = []
            runtime.root.forEachDescendant { if $0.frame.size == CGSize(width: 60, height: 21) { short.append($0) } }
            XCTAssertEqual(short.map(\.frame.minX), [0])
        }
    }

    func testDirectionArrowsMirrorFromRightToLeft() throws {
        for source in [#"ChatListHeaderButtonControl(image: "icon.chatListBack", label: "a", id: "b")"#, #"WidgetNavButton(title: "a", image: "b")"#, #"MenuRow(title: "a", submenu: true)"#] {
            var mirrored = 0
            try root(source, rightToLeft: true).root.forEachDescendant { if $0.children.isEmpty && isMirrored($0) { mirrored += 1 } }
            XCTAssertEqual(mirrored, 1, source)
        }
    }
}
