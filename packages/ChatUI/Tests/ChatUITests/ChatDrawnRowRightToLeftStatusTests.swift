import Colors
import AppKit
import XCTest
import ChatCore
import LoomUI
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatDrawnRowRightToLeftStatusTests: XCTestCase {
    private static let rowSize = ChatDrawnRowRightToLeftScene.rowSize

    private func checkImage(_ color: PlatformColor) -> CGImage {
        let size = CGSize(width: 12, height: 10)
        let image = NSImage(size: size, flipped: false) { _ in
            color.nsColor.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1.5
            path.move(to: NSPoint(x: 1, y: 5))
            path.line(to: NSPoint(x: 4, y: 1.5))
            path.line(to: NSPoint(x: 11, y: 9))
            path.stroke()
            return true
        }
        var rect = CGRect(origin: .zero, size: size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)!
    }

    private struct Ink: Equatable {
        let minX: Int
        let width: Int
        let height: Int
        let pixels: [UInt8]
    }

    private func renderedPair(rightToLeft: Bool, state: CGImage, read: CGImage) throws -> Ink {
        let frames = ChatCompactRowGeometry.rightFrames(.init(date: CGSize(width: 30, height: 12), state: CGSize(width: 12, height: 10), read: CGSize(width: 12, height: 10)),
                                                        isIncoming: false, rightToLeft: rightToLeft)
        let stateFrame = try XCTUnwrap(frames.state).offsetBy(dx: 300, dy: 100)
        let readFrame = try XCTUnwrap(frames.read).offsetBy(dx: 300, dy: 100)
        let images = ChatLoomBubbleImages()
        let names = try XCTUnwrap(images.admit([state, read]))
        func image(_ name: String, _ frame: CGRect, _ id: String) -> String {
            "Image(\"\(name)\").frame(width: \(Int(frame.width)), height: \(Int(frame.height))).offset(x: \(Int(frame.minX)), y: \(Int(frame.minY))).id(\"\(id)\")"
        }
        let mounted = try ChatDrawnRowRightToLeftScene.mount(image(names[0], stateFrame, "state") + "\n" + image(names[1], readFrame, "read"), rightToLeft: rightToLeft, images: images)
        let width = Int(Self.rowSize.width), height = Int(Self.rowSize.height)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(PlatformColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        try XCTUnwrap(mounted.view.layer).render(in: context)
        let all = [UInt8](try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data)
        func inked(_ x: Int, _ y: Int) -> Bool {
            let i = (y * width + x) * 4
            return all[i] < 250 || all[i + 1] < 250 || all[i + 2] < 250
        }
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0 ..< height {
            for x in 0 ..< width where inked(x, y) {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        XCTAssertGreaterThanOrEqual(maxX, minX, "nothing was drawn")
        guard maxX >= minX else { return Ink(minX: 0, width: 0, height: 0, pixels: []) }
        var pixels: [UInt8] = []
        for y in minY ... maxY {
            let row = (y * width + minX) * 4
            pixels += all[row ..< row + (maxX - minX + 1) * 4]
        }
        return Ink(minX: minX, width: maxX - minX + 1, height: maxY - minY + 1, pixels: pixels)
    }

    func testTheSentAndReadChecksRenderUnmirroredInARightToLeftRow() throws {
        let state = checkImage(PlatformColor(.systemRed))
        let read = checkImage(PlatformColor(.systemBlue))
        let ltr = try renderedPair(rightToLeft: false, state: state, read: read)
        let rtl = try renderedPair(rightToLeft: true, state: state, read: read)
        XCTAssertGreaterThan(ltr.minX, Int(Self.rowSize.width) / 2)
        XCTAssertLessThan(rtl.minX + rtl.width, Int(Self.rowSize.width) / 2)
        XCTAssertEqual(ltr.width, rtl.width)
        XCTAssertEqual(ltr.height, rtl.height)
        XCTAssertTrue(ltr.pixels == rtl.pixels, "the check pair drawn right to left differs from the left-to-right pair")
    }

    func testTheCheckPairKeepsItsPlaceAndWidthInARightToLeftStamp() {
        let right = ChatCompactRowGeometry.Right(date: CGSize(width: 30, height: 12), state: CGSize(width: 12, height: 10), read: CGSize(width: 12, height: 10))
        let ltr = ChatCompactRowGeometry.rightFrames(right, isIncoming: false, rightToLeft: false)
        let rtl = ChatCompactRowGeometry.rightFrames(right, isIncoming: false, rightToLeft: true)
        XCTAssertEqual(ltr.width, rtl.width)
        XCTAssertEqual(ltr.date, rtl.date)
        guard let ls = ltr.state, let lr = ltr.read, let rs = rtl.state, let rr = rtl.read else { return XCTFail() }
        XCTAssertEqual(ls.union(lr), rs.union(rr))
        XCTAssertEqual(lr.minX - ls.minX, -(rr.minX - rs.minX))
    }
}
