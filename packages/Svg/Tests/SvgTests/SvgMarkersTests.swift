#if !os(macOS)
import Foundation
@testable import Svg
import XCTest

final class SvgMarkersTests: XCTestCase {
    private static let names = ["00000000": ".", "ff0000ff": "R", "00ff00ff": "G", "0000ffff": "B", "000000ff": "K", "80000080": "r"]

    private func check(_ body: String, _ expected: [String], _ marker: String = "markerWidth=\"2\" markerHeight=\"1\"", _ content: String = "<rect width=\"9\" height=\"9\" fill=\"red\"/>", line: UInt = #line) throws {
        let units = marker.contains("Units") ? "" : "markerUnits=\"userSpaceOnUse\""
        let file = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 6 4\" fill=\"none\"><marker id=\"m\" \(units) \(marker)>\(content)</marker>\(body)</svg>".utf8)
        let image = try XCTUnwrap(SvgColorPicture(file)?.image(scale: 1), body, line: line)
        XCTAssertEqual((0 ..< image.height).map { row in
            (0 ..< image.width).map { column in
                let start = row * image.bytesPerRow + column * 4, color = [2, 1, 0, 3].map { String(Int(image.pixels[start + $0]) + 256, radix: 16).dropFirst() }.joined()
                return Self.names[color] ?? "<\(color)>"
            }.joined()
        }, expected, body + marker, line: line)
    }

    func testMarkersAreAtTheCornersOfALine() throws {
        try check(##"<path d="M0 0h2v1h2v1" marker-start="url(#m)"/>"##, ["RR....", "......", "......", "......"])
        try check(##"<path d="M0 0h2v1h2v1" marker-end="url(#m)"/>"##, ["......", "......", "....RR", "......"])
        try check(##"<polyline points="0,0 2,1 0,2 4,3" marker-mid="url(#m)"/>"##, ["......", "..RR..", "RR....", "......"])
        try check(##"<g style="marker:url(#m)"><line x1="1" y1="1" x2="4" y2="3"/><rect y="2" width="1" height="1"/></g>"##, ["......", ".RR...", "......", "....RR"])
        try check(##"<polygon points="0,0 2,1 0,2" marker-mid="url(#m)"/><polygon points="4,0 4,3" marker-end="url(#m)"/>"##, ["....RR", "..RR..", "RR....", "......"])
        try check(##"<path d="M0 0L2 1M4 0L4 3" marker-mid="url(#m)"/><path d="M0 2a1 1 0 0 1 2 0a1 1 0 0 0 2 1" marker-mid="url(#m)"/>"##, ["....RR", "..RR..", "..RR..", "......"])
        try check(##"<path d="M0 0h2" marker="url(#m)"/><path d="M0 2h2" marker-end="url(#m)"/>"##, ["......", "......", "..RR..", "......"])
        try check(##"<path d="M0 0h2v1" marker-end="url(#x)" marker-start="none"/><path d="M0 1h2" visibility="hidden" marker-end="url(#m)"/><clipPath id="c"><path d="M0 0h1v1h-1z" marker-end="url(#m)"/></clipPath><rect width="6" height="4" fill="#00f" clip-path="url(#c)"/>"##, ["B.....", "......", "......", "......"])
    }

    func testMarkersFollowTheDirection() throws {
        try check(##"<path d="M2 0v2" marker-start="url(#m)" marker-end="url(#m)"/>"##, [".R....", ".R....", ".R....", ".R...."], "markerWidth=\"2\" markerHeight=\"1\" orient=\"auto\"")
        try check(##"<path d="M0 4L2 2L4 4" marker-mid="url(#m)"/>"##, ["......", "......", "..RR..", "......"], "markerWidth=\"2\" markerHeight=\"1\" orient=\"auto\"")
        try check(##"<path d="M2 2h2" style="marker:url(#m)"/>"##, ["......", "RR....", "....RR", "......"], "markerWidth=\"2\" markerHeight=\"1\" orient=\"auto-start-reverse\"")
        try check(##"<path d="M2 2h2" marker-end="url(#m)"/>"##, ["......", "..RR..", "......", "......"], "markerWidth=\"2\" markerHeight=\"1\" orient=\".5turn\"")
        try check(##"<path d="M4 2h-2z" marker-start="url(#m)"/>"##, ["......", "......", "...R..", "...R.."], "markerWidth=\"2\" markerHeight=\"1\" orient=\"100grad\"")
        try check(##"<path d="M2 1h2v2h-2z" marker-end="url(#m)" transform="rotate(45 2 1)"/>"##, ["..RR..", "......", "......", "......"], "markerWidth=\"2\" markerHeight=\"1\" refY=\"1\" orient=\"auto\"")
        try check(##"<path d="M2 1c0 0 0 0 2 0c0 0 0 1 0 1z" marker-start="url(#m)"/>"##, ["......", "..RR..", "......", "......"], "markerWidth=\"2\" markerHeight=\"1\"")
    }

    func testTheFrameOfAMarker() throws {
        let line = ##"<path d="M2 2h2" stroke-width="2" marker-end="url(#m)"/>"##
        try check(line, ["......", "......", "....RR", "....RR"], "markerWidth=\"1\" markerHeight=\"1\" markerUnits=\"strokeWidth\"")
        try check(line, ["......", "...RR.", "...RR.", "......"], "markerWidth=\"2\" markerHeight=\"2\" viewBox=\"0 0 10 10\" refX=\"5\" refY=\"5\"", "<rect width=\"10\" height=\"10\" fill=\"red\"/>")
        try check(line, ["......", "...RR.", "...RR.", "......"], "markerWidth=\"2\" markerHeight=\"2\" viewBox=\"-5 -5 10 10\" refX=\"center\" refY=\"center\"", "<rect x=\"-9\" y=\"-9\" width=\"90\" height=\"90\" fill=\"red\"/>")
        try check(line, ["......", "..RR..", "..RR..", "......"], "markerWidth=\"2\" markerHeight=\"2\" refX=\"right\" refY=\"50%\"")
        try check(line, ["....RR", "....RR", "....RR", "....RR"], "markerWidth=\"1\" markerHeight=\"1\" overflow=\"visible\" refY=\"2\"")
        try check(line, [String](repeating: "......", count: 4), "markerWidth=\"0\" markerHeight=\"1\"")
        try check(line, ["......", "......", "....RR", "....RR"], "markerWidth=\"2\" markerHeight=\"2\" display=\"none\" transform=\"scale(9)\"")
        try check(##"<path d="M0 0h2" stroke-width="0" marker-end="url(#m)" opacity=".5"/>"##, ["..rr..", "......", "......", "......"])
        try check(##"<path d="M0 0h2" fill="blue" stroke="lime" stroke-width=".01" marker-start="url(#m)"/>"##.replacingOccurrences(of: ".01\"", with: ".01\" stroke-opacity=\"0\""), ["GB....", "......", "......", "......"],
                  "markerWidth=\"2\" markerHeight=\"1\"", "<path d=\"M0 0h1v1h-1z\" fill=\"context-stroke\"/><path d=\"M1 0h1v1h-1z\" fill=\"context-fill\"/>")
        try check(##"<g fill="blue"><path d="M0 0h2" marker-end="url(#m)"/></g>"##, ["..KK..", "......", "......", "......"], "markerWidth=\"2\" markerHeight=\"1\" fill=\"#000\"", "<path d=\"M0 0h9v9h-9z\"/>")
    }

    func testMarkersEnd() throws {
        try check(##"<path d="M0 0h2v2" style="marker:url(#m)"/>"##, ["RRRR..", "......", "..RR..", "......"], "markerWidth=\"2\" markerHeight=\"1\"", "<path d=\"M0 0h9v9h-9z\" fill=\"red\" style=\"marker:url(#m)\"/><use href=\"#u\"/><path id=\"u\" d=\"M0 0h1v1\" style=\"marker:url(#m)\"/>")
        for (x, body) in [("1e38", "M0 0h1e38v1e38"), ("nan", "M0 0h9"), ("-1", "M1 1"), ("1e-38", "M0 0" + String(repeating: "h0", count: 1 << 8)), ("1", "M0 3" + String(repeating: "h1v-1h-1v1", count: 1 << 6))] {
            for name in ["markerWidth", "refX", "orient", "viewBox"] {
                let file = Data("<svg viewBox=\"0 0 6 4\"><marker id=\"m\" \(name)=\"\(name == "viewBox" ? "0 0 \(x) \(x)" : x)\"><path d=\"M0 0h1v1\"/></marker><path fill=\"none\" d=\"\(body)\" style=\"marker:url(#m)\"/><path d=\"M5 0h1v1h-1z\"/></svg>".utf8)
                XCTAssertNotNil(SvgColorPicture(file)?.image(scale: 1), name + x)
            }
        }
        let many = "<svg><marker id=\"m\"><path d=\"M0 0h1v1\"/></marker><path fill=\"none\" d=\"M0 3\(String(repeating: "h1v-1h-1v1", count: 1 << 8))\" style=\"marker:url(#m)\"/><path d=\"M5 0h1v1h-1z\"/></svg>"
        let canvas = try XCTUnwrap(SvgCanvas(size: CGSize(width: 6, height: 4), scale: 1, mostWork: 1 << 17)), tree = try XCTUnwrap(SvgTree(Array(many.utf8)))
        SvgPainter(tree, canvas) { _ in [] }.paint(SIMD2(6, 4), nil, scale: 1)
        XCTAssertEqual(canvas.image()?.pixels[23], 255)
        XCTAssertFalse(canvas.hasRoomAside)
    }
}
#endif
