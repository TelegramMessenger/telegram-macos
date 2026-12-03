import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class SelectionShapeTests: XCTestCase {
    func elements(_ path: CGPath) -> (moves: Int, arcs: Int, lines: Int) {
        var moves = 0, arcs = 0, lines = 0
        path.applyWithBlock { e in
            switch e.pointee.type {
            case .moveToPoint: moves += 1
            case .addCurveToPoint, .addQuadCurveToPoint: arcs += 1
            case .addLineToPoint: lines += 1
            default: break
            }
        }
        return (moves, arcs, lines)
    }

    func testSingleLineIsRoundedRect() {
        let rect = CGRect(x: 10, y: 0, width: 100, height: 16)
        let path = LoomSelectionShape.path([rect], radius: 4)
        XCTAssertEqual(elements(path).moves, 1)
        XCTAssertEqual(elements(path).arcs, 4)
        XCTAssertEqual(path.boundingBoxOfPath.height, rect.height, accuracy: 0.001)
        XCTAssertEqual(path.boundingBoxOfPath.width, rect.width, accuracy: 0.001)
        XCTAssertFalse(path.contains(CGPoint(x: 10.3, y: 0.3)))
        XCTAssertTrue(path.contains(CGPoint(x: 14, y: 4)))
        XCTAssertTrue(path.contains(CGPoint(x: 60, y: 0.5)))
    }

    func testConsecutiveLinesTouchWithoutGaps() {
        let rects = [CGRect(x: 0, y: 0, width: 200, height: 14), CGRect(x: 0, y: 17, width: 120, height: 14), CGRect(x: 0, y: 34, width: 200, height: 14)]
        let groups = LoomSelectionShape.groups(rects)
        XCTAssertEqual(groups.count, 1)
        let g = groups[0]
        XCTAssertEqual(g[0].maxY, g[1].minY, accuracy: 0.001)
        XCTAssertEqual(g[1].maxY, g[2].minY, accuracy: 0.001)
        let path = LoomSelectionShape.path(rects, radius: 4)
        XCTAssertEqual(elements(path).moves, 1)
        for y in stride(from: CGFloat(1), through: 47, by: 0.5) {
            XCTAssertTrue(path.contains(CGPoint(x: 60, y: y)), "gap at \(y)")
        }
    }

    func testConvexAndConcaveCornersAreRounded() {
        let short = CGRect(x: 0, y: 0, width: 60, height: 16)
        let long = CGRect(x: 0, y: 16, width: 200, height: 16)
        let path = LoomSelectionShape.path([short, long], radius: 4)
        XCTAssertEqual(elements(path).moves, 1)
        XCTAssertEqual(elements(path).arcs, 6)
        XCTAssertTrue(path.contains(CGPoint(x: 61, y: 15.5)), "concave corner filled with an inverse fillet")
        XCTAssertFalse(path.contains(CGPoint(x: 199.5, y: 16.3)), "convex corner rounded")
        XCTAssertFalse(path.contains(CGPoint(x: 0.3, y: 0.3)))
        let reversed = LoomSelectionShape.path([long.offsetBy(dx: 0, dy: -16), short.offsetBy(dx: 0, dy: 16)], radius: 4)
        XCTAssertEqual(elements(reversed).arcs, 6)
        XCTAssertTrue(reversed.contains(CGPoint(x: 61, y: 16.5)))
    }

    func testRadiusClampsForTinyLines() {
        XCTAssertEqual(LoomSelectionShape.radius(lineHeight: 16), 4)
        XCTAssertEqual(LoomSelectionShape.radius(lineHeight: 32), 8)
        XCTAssertLessThanOrEqual(LoomSelectionShape.radius(lineHeight: 3), 1.5)
        let tiny = CGRect(x: 0, y: 0, width: 50, height: 3)
        let path = LoomSelectionShape.path([tiny], radius: 10)
        XCTAssertEqual(path.boundingBoxOfPath.height, 3, accuracy: 0.01)
        XCTAssertTrue(path.contains(CGPoint(x: 25, y: 1.5)))
    }

    func testDisjointLinesAndEmptyLinesAndRTL() {
        let a = CGRect(x: 150, y: 0, width: 50, height: 16)
        let b = CGRect(x: 0, y: 16, width: 40, height: 16)
        XCTAssertEqual(elements(LoomSelectionShape.path([a, b], radius: 4)).moves, 2)
        let rtl = CGRect(x: 120, y: 0, width: -80, height: 16)
        let empty = CGRect(x: 0, y: 16, width: 0, height: 16)
        let last = CGRect(x: 0, y: 32, width: 100, height: 16)
        let path = LoomSelectionShape.path([rtl, empty, last], radius: 4)
        XCTAssertFalse(path.isEmpty)
        XCTAssertEqual(path.boundingBoxOfPath.minX, 0, accuracy: 0.01)
        XCTAssertEqual(path.boundingBoxOfPath.maxX, 120, accuracy: 0.01)
    }

    func testSvgRoundTrips() {
        let path = LoomSelectionShape.path([CGRect(x: 0, y: 0, width: 60, height: 16), CGRect(x: 0, y: 16, width: 200, height: 16)], radius: 4)
        let data = LoomSelectionShape.svg(path, offset: CGPoint(x: 10, y: 5))
        let parsed = try! XCTUnwrap(LoomEffects.path(data))
        XCTAssertEqual(parsed.boundingBoxOfPath.minX, 10, accuracy: 0.05)
        XCTAssertEqual(parsed.boundingBoxOfPath.maxY, 37, accuracy: 0.05)
    }

    func testSelectionLayerHasNoImplicitAnimation() throws {
        let source = """
        Screen {
            Footer(text: "First words here\\nSecond part with a link end", selectable: true)
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        var footer: Element?
        view.runtime.root.forEachDescendant { if footer == nil, $0.kind == .text, $0.style.text.hasPrefix("First") { footer = $0 } }
        let e = try XCTUnwrap(footer)
        view.setTextSelection(e, NSRange(location: 0, length: 20))
        let layer = try XCTUnwrap(e.renderObject as? TextLayer)
        XCTAssertNotNil(layer.selection)
        for key in ["contents", "path", "frame", "bounds", "position", "opacity"] {
            XCTAssertTrue(layer.action(forKey: key) is NSNull, key)
            for sub in layer.sublayers ?? [] { XCTAssertTrue(sub.action(forKey: key) is NSNull || sub.action(forKey: key) == nil, key) }
        }
        XCTAssertTrue(LoomPathMask().action(forKey: "path") is NSNull)
        _ = window
    }
}
