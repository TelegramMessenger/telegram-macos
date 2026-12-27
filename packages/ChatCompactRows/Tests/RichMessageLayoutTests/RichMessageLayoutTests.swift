import Foundation
import LoomCore
import LoomUI
import PlatformServices
import RichMessageLayout
import XCTest

private enum Geometry: RichMessageGeometry {}

private struct FixedLine: PlatformTextLine {
    let stringRange: NSRange
    var isRightToLeft = false
    var metrics: TextLineMetrics { TextLineMetrics(width: width, ascent: 8, descent: 2, leading: 0) }
    var width: CGFloat { CGFloat(stringRange.length) * 10 }
    var trailingWhitespace: CGFloat { 0 }
    func offset(at index: Int) -> CGFloat {
        let x = CGFloat(min(max(0, index - stringRange.location), stringRange.length)) * 10
        return isRightToLeft ? width - x : x
    }
    func index(at position: CGPoint) -> Int { stringRange.location }
    func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] { [] }
}

final class RichMessageLayoutTests: XCTestCase {
    private typealias Reveal = ChatLoomDrawnRichTextReveal

    private let lines = [FixedLine(stringRange: NSRange(location: 0, length: 6)), FixedLine(stringRange: NSRange(location: 6, length: 4))]
    private let origins = [CGPoint(x: 5, y: 12), CGPoint(x: 5, y: 28)]

    private func stream(_ observations: [(time: Double, length: Int)], finalized: (time: Double, length: Int)? = nil, latest: Int, noAnimate: Bool = false) -> Reveal.Stream {
        Reveal.Stream(start: 100, initialCount: 0, initialLength: observations.first?.length ?? 0, observations: observations, finalized: finalized,
                      latest: latest, noAnimate: noAnimate)
    }

    func testLinkIsHitOnEveryLineItCovers() {
        let links = [(range: NSRange(location: 4, length: 4), value: "wrapped"), (range: NSRange(location: 9, length: 1), value: "last")]
        func hit(_ x: CGFloat, _ y: CGFloat) -> (value: String, range: NSRange, rect: CGRect)? {
            ChatLoomDrawnRichText.link(at: CGPoint(x: x, y: y), in: links, lines: lines, origins: origins)
        }
        XCTAssertEqual(hit(50, 10)?.rect, CGRect(x: 45, y: 4, width: 20, height: 10))
        XCTAssertEqual(hit(10, 25)?.rect, CGRect(x: 5, y: 20, width: 20, height: 10))
        XCTAssertEqual(hit(10, 25)?.range, NSRange(location: 4, length: 4))
        XCTAssertEqual(hit(40, 25)?.value, "last")
        XCTAssertNil(hit(44, 10))
        XCTAssertNil(hit(30, 25))
        XCTAssertNil(hit(50, 17))
        XCTAssertNil(ChatLoomDrawnRichText.link(at: CGPoint(x: 50, y: 10), in: links, lines: [FixedLine](), origins: []))
        XCTAssertNil(ChatLoomDrawnRichText.link(at: CGPoint(x: 50, y: 10), in: [(range: NSRange, value: String)](), lines: lines, origins: origins))
    }

    func testRightToLeftLinkIsMeasuredFromItsLeftEdge() {
        let line = FixedLine(stringRange: NSRange(location: 0, length: 6), isRightToLeft: true)
        let links = [(range: NSRange(location: 0, length: 2), value: 1)]
        let hit = ChatLoomDrawnRichText.link(at: CGPoint(x: 50, y: 10), in: links, lines: [line], origins: [CGPoint(x: 5, y: 12)])
        XCTAssertEqual(hit?.rect, CGRect(x: 45, y: 4, width: 20, height: 10))
        XCTAssertNil(ChatLoomDrawnRichText.link(at: CGPoint(x: 10, y: 10), in: links, lines: [line], origins: [CGPoint(x: 5, y: 12)]))
    }

    func testClickHitsTheTopmostButton() {
        let anchors = [(id: ChatLoomDrawnRichText.buttonAnchorId(3), frame: CGRect(x: 0, y: 0, width: 50, height: 20)),
                       (id: ChatLoomDrawnRichText.buttonAnchorId(14), frame: CGRect(x: 40, y: 0, width: 50, height: 20)),
                       (id: "richtext:code:0", frame: CGRect(x: 80, y: 0, width: 50, height: 20))]
        func index(_ x: CGFloat) -> Int? { ChatLoomDrawnRichText.buttonAnchor(at: CGPoint(x: x, y: 10), in: anchors) }
        XCTAssertEqual([10, 45, 85, 200].map(index), [3, 14, nil, nil])
        XCTAssertEqual(anchors[0].id, "richtext:button:3")
        XCTAssertNil(ChatLoomDrawnRichText.buttonIndex(anchorId: "richtext:button:"))
        XCTAssertNil(ChatLoomDrawnRichText.buttonIndex(anchorId: "richtext:button:x"))
    }

    func testIdsOfPiecesScrollersAndVideos() {
        XCTAssertEqual(["rt12.4.2", "rt0.", "rt7", "rt.1", "", "richtext:showMore", "rt🤡.1"].map(Reveal.topIndex), [12, 0, nil, nil, nil, nil, nil])
        XCTAssertEqual(Geometry.scrollerThumbId("rt1.2"), "rt1.2.thumb")
        XCTAssertEqual([(false, false), (true, false), (false, true), (true, true)].map { Geometry.videoArgument(3, square: $0.0, round: $0.1) },
                       ["video.3.0", "video.3.1", "video.3.2", "video.3.2"])
    }

    func testRevealCatchesUpAndOnlyMovesForward() throws {
        let live = Reveal.simulate(stream([(100, 40), (100.5, 90)], latest: 90), now: 101)
        XCTAssertFalse(live.complete)
        XCTAssertEqual(live.samples.map(\.count), live.samples.map(\.count).sorted())
        XCTAssertLessThanOrEqual(try XCTUnwrap(live.samples.first).time, Reveal.frame)
        XCTAssertLessThanOrEqual(try XCTUnwrap(live.samples.last).time, Reveal.horizon + Reveal.frame)
        let done = Reveal.simulate(stream([(100, 40), (100.5, 90)], finalized: (101, 90), latest: 90), now: 101)
        XCTAssertTrue(done.complete)
        XCTAssertEqual(done.samples.last?.count, 90)
        let shortened = Reveal.simulate(stream([(100, 40), (100.5, 4)], finalized: (101, 4), latest: 4), now: 140)
        XCTAssertEqual(shortened.samples.map(\.count).max(), 4)
    }

    func testRevealOfEmptyAndInstantText() {
        let empty = Reveal.simulate(stream([(100, 0)], latest: 0), now: 100)
        XCTAssertEqual(empty.samples, [Reveal.Keyframe(time: 0, count: 0)])
        XCTAssertFalse(empty.complete)
        let instant = Reveal.simulate(stream([], latest: 12, noAnimate: true), now: 5)
        XCTAssertEqual(instant.samples, [Reveal.Keyframe(time: 0, count: 12)])
        XCTAssertTrue(instant.complete)
    }

    func testOnlyRealChangesNeedANewPlan() {
        typealias Streams = [RichRevealKey<String>: Reveal.Stream]
        let old = stream([(100, 40)], latest: 40)
        let base: Streams = [.main: old]
        XCTAssertFalse(Reveal.observed(base, base))
        XCTAssertFalse(Reveal.observed(Streams(), Streams()))
        XCTAssertFalse(Reveal.observed(base, [.main: stream([(100.7, 40)], latest: 40)]))
        for changed in [stream([(100, 40), (101, 40)], latest: 40), stream([(100, 40)], latest: 41), stream([(100, 40)], finalized: (101, 40), latest: 40),
                        stream([(100, 40)], latest: 40, noAnimate: true)] {
            XCTAssertTrue(Reveal.observed(base, [.main: changed]))
        }
        XCTAssertTrue(Reveal.observed(base, [.segment("a"): old]))
        XCTAssertTrue(Reveal.observed([.segment("a"): old], [.segment("a"): old, .segment("b"): old]))
    }

    func testCellsKeepTheRoundCornersOfTheirTable() {
        let outer = CGRect(x: 0, y: 0, width: 100, height: 60)
        XCTAssertEqual(Geometry.corners(of: outer, in: outer, radius: 8), RichCorners(8, 8, 8, 8))
        XCTAssertEqual(Geometry.corners(of: CGRect(x: 50, y: 30, width: 50, height: 30), in: outer, radius: 8), RichCorners(0, 0, 0, 8))
        XCTAssertEqual(Geometry.corners(of: CGRect(x: 0, y: 56.272, width: 160, height: 30), in: CGRect(x: 0, y: 56.272, width: 320, height: 60), radius: 8), RichCorners(8, 0, 0, 0))
        XCTAssertEqual(Geometry.corners(of: CGRect(x: 0, y: 4, width: 50, height: 20), in: outer, radius: 0), RichCorners(0, 0, 0, 0))
        XCTAssertNil(Geometry.corners(of: CGRect(x: 0, y: 4, width: 50, height: 20), in: outer, radius: 8))
        XCTAssertNil(Geometry.corners(of: CGRect(x: 0, y: 0, width: 5, height: 60), in: outer, radius: 8))
        XCTAssertNil(Geometry.corners(of: CGRect(x: 60, y: 0, width: 50, height: 20), in: outer, radius: 0))
        XCTAssertEqual(Geometry.viewportCorners(CGRect(x: 60, y: 0, width: 90, height: 60), outer: outer, radius: 8), RichCorners(0, 8, 0, 8))
        XCTAssertEqual(Geometry.viewportCorners(CGRect(x: 0.5, y: 10, width: 20, height: 50), outer: outer, radius: 8), RichCorners(0, 0, 8, 0))
    }

    func testOnlyMediaAtTheEdgeTakesTheCornersOfTheBubble() {
        let clip = RichBleedClip(rect: CGRect(x: 10, y: 10, width: 200, height: 100), corners: LoomImageOptions(topLeft: 1, topRight: 2, bottomLeft: 3, bottomRight: 4))
        XCTAssertNil(clip.corners(touching: CGRect(x: 20, y: 10, width: 100, height: 50)))
        XCTAssertEqual(clip.corners(touching: CGRect(x: 10, y: 10, width: 200, height: 50)), LoomImageOptions(topLeft: 1, topRight: 2))
        XCTAssertEqual(clip.corners(touching: CGRect(x: 110, y: 60, width: 100, height: 50)), LoomImageOptions(bottomRight: 4))
        XCTAssertEqual(clip.corners(touching: CGRect(x: 10, y: 30, width: 200, height: 20)), LoomImageOptions())
    }

    func testSideBarsKnowTheirEdge() {
        let quote = CGRect(x: 10, y: 0, width: 100, height: 40)
        func trailing(_ bar: CGRect, _ radius: CGFloat = 4) -> Bool? { Geometry.isTrailingBar(bar, in: quote, radius: radius) }
        XCTAssertEqual(trailing(CGRect(x: 10, y: 0, width: 3, height: 40)), false)
        XCTAssertEqual(trailing(CGRect(x: 107, y: 0, width: 3, height: 40)), true)
        XCTAssertEqual(trailing(quote), false)
        XCTAssertNil(trailing(CGRect(x: 50, y: 0, width: 3, height: 40)))
        XCTAssertNil(trailing(CGRect(x: 10, y: 0, width: 3, height: 40), 21))
        XCTAssertNil(trailing(CGRect(x: 10, y: 1, width: 3, height: 39)))
    }

    func testMarksMirrorForRightToLeftText() {
        let quote = CGRect(x: 10, y: 20, width: 100, height: 40), size = CGSize(width: 9, height: 7)
        XCTAssertEqual(Geometry.quoteIconFrame(size, in: quote, rtl: false), CGRect(x: 97, y: 24, width: 9, height: 7))
        XCTAssertEqual(Geometry.quoteIconFrame(size, in: quote, rtl: true), CGRect(x: 14, y: 24, width: 9, height: 7))
        let area = Geometry.quoteChevronArea(in: quote, rtl: true)
        XCTAssertEqual(area, CGRect(x: 12, y: 21, width: 22, height: 22))
        XCTAssertEqual(Geometry.quoteChevronArea(in: quote, rtl: false).maxX, 108)
        XCTAssertEqual(Geometry.quoteChevronFrame(in: area), CGRect(x: 18, y: 29.5, width: 10, height: 5))
        let title = CGRect(x: 0, y: 0, width: 200, height: 31), header = title.offsetBy(dx: 5, dy: 50)
        func chevron(_ rtl: Bool) -> CGRect { Geometry.detailsChevronFrame(title: title, header: header, sideInset: 12, rtl: rtl, scale: 1) }
        XCTAssertEqual(chevron(false), CGRect(x: 21, y: 62.5, width: 10, height: 5))
        XCTAssertEqual(chevron(true), CGRect(x: 179, y: 62.5, width: 10, height: 5))
        XCTAssertEqual(Geometry.copyIconFrame(size, in: CGRect(x: 0, y: 0, width: 80, height: 21)), CGRect(x: 65, y: 7, width: 9, height: 7))
        XCTAssertEqual(Geometry.codeHeaderBaseline(height: 20, glyphs: CGRect(x: 0, y: -2, width: 30, height: 10)), CGPoint(x: 8, y: 14))
    }

    func testRulesUnderAndThroughText() {
        let word = CGRect(x: 10, y: 5, width: 30, height: 20)
        XCTAssertEqual(Geometry.highlightFrame(word), CGRect(x: 8, y: 3, width: 34, height: 24))
        XCTAssertEqual(Geometry.strikeFrame(word, lineHeight: 15), CGRect(x: 10, y: 13, width: 30, height: 1))
        let button = CGRect(x: 100, y: 50, width: 80, height: 25)
        XCTAssertEqual(Geometry.buttonStrikeFrame((40, 10), labelX: 110, in: button), CGRect(x: 20, y: 12, width: 30, height: 1))
        XCTAssertNil(Geometry.buttonStrikeFrame((10, 10), labelX: 110, in: button))
    }

    func testScrollerAndBadgeFitNarrowMessages() {
        func scroller(_ width: CGFloat, _ content: CGFloat) -> (track: CGRect, thumb: CGRect) {
            Geometry.tableScroller(of: CGRect(x: 0, y: 0, width: width, height: 100), at: CGPoint(x: 10, y: 20), contentWidth: content, height: 20)
        }
        XCTAssertEqual(scroller(208, 416).track, CGRect(x: 14, y: 104, width: 200, height: 12))
        XCTAssertEqual(scroller(208, 416).thumb, CGRect(x: 14, y: 104, width: 100, height: 12))
        XCTAssertEqual(scroller(208, 100_000).thumb.width, 28)
        XCTAssertEqual(scroller(28, 400).thumb.width, 20)
        let text = CGSize(width: 30, height: 14)
        XCTAssertEqual(Geometry.durationBadgeFrame(text, in: CGRect(x: 10, y: 20, width: 52, height: 32)), CGRect(x: 16, y: 26, width: 40, height: 20))
        XCTAssertNil(Geometry.durationBadgeFrame(text, in: CGRect(x: 10, y: 20, width: 51, height: 32)))
        XCTAssertNil(Geometry.durationBadgeFrame(text, in: CGRect(x: 10, y: 20, width: 52, height: 31)))
    }
}

#if !canImport(CoreGraphics)
private struct ShapedLine: PlatformTextLine {
    let line: LoomShapedLine
    var metrics: TextLineMetrics {
        let bounds = line.typographicBounds
        return TextLineMetrics(width: bounds.width, ascent: bounds.ascent, descent: bounds.descent, leading: bounds.leading)
    }
    var width: CGFloat { line.typographicBounds.width }
    var trailingWhitespace: CGFloat { line.typographicBounds.trailingWhitespace }
    var stringRange: NSRange { line.characterRange }
    func offset(at index: Int) -> CGFloat { line.caret(at: index).primary }
    func index(at position: CGPoint) -> Int { line.character(at: position) }
    func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] { [] }
}

extension RichMessageLayoutTests {
    func testLinksInRealLines() throws {
        for (text, link) in [("open the link", "link"), ("a 🤡 link", "link"), ("שלום קישור עולם", "קישור")] {
            let range = (text as NSString).range(of: link)
            let line = ShapedLine(line: LoomCoreTextBackend.Label(text, font: .systemFont(ofSize: 15)).line)
            let middle = (line.offset(at: range.location) + line.offset(at: NSMaxRange(range))) / 2
            func hit(_ x: CGFloat) -> CGRect? {
                ChatLoomDrawnRichText.link(at: CGPoint(x: 7 + x, y: 30), in: [(range: range, value: 0)], lines: [line], origins: [CGPoint(x: 7, y: 32)])?.rect
            }
            let rect = try XCTUnwrap(hit(middle), text)
            XCTAssertGreaterThan(rect.width, 0)
            XCTAssertNil(hit(rect.maxX + 1 - 7))
            XCTAssertNil(hit(rect.minX - 1 - 7))
        }
    }
}
#endif
