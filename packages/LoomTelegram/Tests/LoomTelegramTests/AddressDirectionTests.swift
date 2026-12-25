import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class AddressDirectionTests: XCTestCase {
    private func root(_ source: String, rightToLeft: Bool) throws -> LoomRuntime {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("ZStack(alignment: .topLeading) { \(source) }", prelude: LoomPrelude.telegram))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.rightToLeft = rightToLeft
        engine.layout(runtime.root, in: CGSize(width: 400, height: 400))
        XCTAssertEqual(runtime.root.rightToLeft, rightToLeft)
        return runtime
    }

    private func place(_ element: Element) -> CGPoint {
        var point = CGPoint.zero, next: Element? = element
        while let current = next {
            point.x += current.frame.minX
            point.y += current.frame.minY
            next = current.layoutParent
        }
        return point
    }

    private func rows(_ source: String, rightToLeft: Bool) throws -> [[String]] {
        let runtime = try root(source, rightToLeft: rightToLeft)
        var rows: [CGFloat: [(x: CGFloat, text: String)]] = [:]
        runtime.root.forEachDescendant {
            guard $0.kind == .text else { return }
            let point = place($0)
            rows[point.y, default: []].append((point.x, $0.style.text))
        }
        return rows.sorted { $0.key < $1.key }.map { $0.value.sorted { $0.x < $1.x }.map(\.text) }
    }

    func testAnAddressInATransactionReadsFromLeftToRight() throws {
        for rightToLeft in [false, true] {
            XCTAssertEqual(try rows(#"AddressGroups(groups: ["UQBy", "Abfg", "xY9z"])"#, rightToLeft: rightToLeft), [["UQBy", "Abfg", "xY9z"]], "right to left: \(rightToLeft)")
        }
    }

    func testTheAddressToReceiveAtReadsFromLeftToRight() throws {
        for rightToLeft in [false, true] {
            XCTAssertEqual(try rows(#"AddressGrid(groups: ["UQBy", "4mR3", "kV0p", "9QwE", "rTyU", "iOpA"])"#, rightToLeft: rightToLeft),
                           [["UQBy", "4mR3", "kV0p"], ["9QwE", "rTyU", "iOpA"]], "right to left: \(rightToLeft)")
        }
    }

    func testTheAddressRoundTheCodeStartsAtTheSamePlace() throws {
        for rightToLeft in [false, true] {
            let runtime = try root(#"ReceiveAddressRing(ring: "UQBY 4MR3 KV0P", g: ["size": 12, "offset": 0, "tracking": 0, "inset": 0], moving: false, width: 700, id: "ring")"#, rightToLeft: rightToLeft)
            var ring: Element?
            runtime.root.forEachDescendant { if $0.style.id == "ring" { ring = $0 } }
            let text = try XCTUnwrap(ring), box = try XCTUnwrap(text.parent)
            XCTAssertFalse(box.rightToLeft)
            XCTAssertEqual(text.frame.width, 700)
            XCTAssertEqual(text.frame.minX, 0, "right to left: \(rightToLeft)")
        }
    }
}
