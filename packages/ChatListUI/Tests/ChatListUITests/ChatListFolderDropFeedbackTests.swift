import AppKit
import XCTest
import LoomCore
import LoomCompiler
import LoomUI
@testable import ChatListUI

final class DragFeedbackTests: XCTestCase {
    func testRealTargetSnapshotsWaveAndCleanup() throws {
        let source = """
        VStack(spacing: 0) {
            HStack {
                Rect().frame(width: 32, height: 32).background(.accent).id("icon")
                Rect().frame(width: 12, height: 12).background(.text).id("badge")
                Text("Folder").font(size: 10).id("title")
            }.frame(height: 60).id("row")
        }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 140, height: 140))
        view.updateNow()
        let targets = ChatListFolderLoomTargets(view: view)
        targets.update([("row", ["icon", "badge", "title"])])
        let row = try XCTUnwrap(targets.row("row"))
        let contents = try XCTUnwrap(targets.contents("row"))
        let images = try contents.map { content -> CGImage in
            try XCTUnwrap((content as? ChatListFolderLoomSurfaceView)?.surface.snapshot(scale: 2))
        }
        let host = ChatListFolderDropOverlayView(frame: view.bounds)
        host.wantsLayer = true
        view.addSubview(host)
        let highlight = ChatListFolderDropHighlight(host: host, maskColor: .black)
        let identity = NSObject()
        let feedback = ChatListFolderDropFeedback(filterId: 1, view: row, contents: contents, backdropColor: NSColor.clear.cgColor,
                                                 host: host, appearance: (identity, true, { [(images[0], images[1], images[2]), (images[1], images[1], images[1]), (images[2], images[0], images[2])] }), highlight: highlight)
        XCTAssertTrue(feedback.matches(filterId: 1, contents: contents))
        XCTAssertTrue(feedback.geometryMatches)
        let before = feedback.originalHighlightFrame
        feedback.update(scale: 1.5, selected: true, offset: 5)
        XCTAssertNotEqual(feedback.highlightFrame, before)
        XCTAssertEqual(highlight.accent.sublayers?.count, 2)
        XCTAssertEqual(highlight.neutral.sublayers?.count, 2)
        let layers = try ["icon", "badge", "title"].map { id in try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer) }
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("chatFolderDragHidden.") }) == true })
        feedback.remove()
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("chatFolderDragHidden.") }) != true })
        XCTAssertEqual(highlight.accent.sublayers?.count ?? 0, 0)
        highlight.remove()
    }

    func testTravellingHighlightSeedsRetargetsAndReturnsWithoutRestart() throws {
        let host = ChatListFolderDropOverlayView(frame: CGRect(x: 0, y: 0, width: 80, height: 800))
        host.wantsLayer = true
        let highlight = ChatListFolderDropHighlight(host: host, maskColor: .black)
        let first = CGRect(x: 0, y: 20, width: 80, height: 60)
        let far = CGRect(x: 0, y: 660, width: 80, height: 60)
        highlight.seed(first, filterId: 1)
        XCTAssertEqual(highlight.band.frame, first)
        highlight.move(to: far, filterId: 2, neutral: false)
        let travel = try XCTUnwrap(highlight.band.animation(forKey: "chatFolderDropTravel") as? CAAnimationGroup)
        XCTAssertEqual(travel.duration, 0.7, accuracy: 0.001)
        let positions = try XCTUnwrap(travel.animations?.first as? CAKeyframeAnimation)
        XCTAssertEqual((positions.values?.first as? NSValue)?.pointValue.y, first.midY)
        let remaining = highlight.remaining
        highlight.move(to: far, filterId: 2, neutral: false)
        XCTAssertLessThanOrEqual(highlight.remaining, remaining)
        highlight.move(to: CGRect(x: 0, y: 300, width: 80, height: 60), filterId: 3, neutral: true)
        XCTAssertEqual(highlight.neutral.opacity, 1)
        XCTAssertEqual(highlight.accent.opacity, 0)
        highlight.move(to: first, filterId: 1, neutral: false, settling: true)
        XCTAssertEqual(highlight.band.frame, first)
        XCTAssertEqual(highlight.accent.opacity, 1)
        highlight.remove()
        XCTAssertNil(highlight.content.superlayer)
        XCTAssertNil(highlight.band.animation(forKey: "chatFolderDropTravel"))
    }
}
