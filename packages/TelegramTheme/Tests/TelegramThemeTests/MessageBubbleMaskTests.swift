import AppKit
import TelegramTheme
import LoomAppKit; import Colors; import FoundationUtils
import XCTest

final class MessageBubbleMaskTests: XCTestCase {
    func testTintedBubblesReuseTheDisplayMaskAtEachScale() {
        let previousScale = System.backingScale
        defer { System.updateScaleFactor(previousScale) }
        let variants: [MessageBubbleImageNeighbors] = [.none, .top(side: false), .top(side: true), .bottom, .both, .side, .extracted]
        for scale: CGFloat in [1, 2] {
            System.updateScaleFactor(scale)
            for incoming in [false, true] {
                for neighbors in variants {
                    let (mask, caps) = messageBubbleMaskImage(incoming: incoming, neighbors: neighbors)
                    let (tinted, _) = messageBubbleImageModern(incoming: incoming, fillColor: PlatformColor.white.withAlphaComponent(0.5), neighbors: neighbors)
                    XCTAssertTrue(mask === messageBubbleMaskImage(incoming: incoming, neighbors: neighbors).0)
                    XCTAssertEqual(mask.width, Int(38 * scale))
                    XCTAssertEqual(mask.height, Int(32 * scale))
                    XCTAssertEqual(caps.left, incoming ? 21 : 16)
                    XCTAssertEqual(caps.right, incoming ? 16 : 21)
                    XCTAssertEqual(caps.top, 16)
                    XCTAssertEqual(caps.bottom, 15)
                    let pixels = NSBitmapImageRep(cgImage: mask)
                    let color = NSBitmapImageRep(cgImage: tinted)
                    let tailX = incoming ? 5 : 32
                    let hasTail = neighbors == .none || neighbors == .bottom
                    for (x, y, alpha) in [(19, 16, 1.0), (tailX, 30, hasTail ? 1.0 : 0.0), (tailX, 1, 0.0)] {
                        let px = x * Int(scale)
                        let py = y * Int(scale)
                        XCTAssertEqual(pixels.colorAt(x: px, y: py)?.alphaComponent ?? -1, CGFloat(alpha), accuracy: 0.01)
                        XCTAssertEqual(color.colorAt(x: px, y: py)?.alphaComponent ?? -1, CGFloat(alpha / 2), accuracy: 0.01)
                    }
                }
            }
        }
    }

    func testSkinShapeSquaresTheTailCornerAndAddsTheDesktopTail() {
        let previousScale = System.backingScale
        defer {
            System.updateScaleFactor(previousScale)
            MessageBubbleStyle.apply(.standard)
        }
        System.updateScaleFactor(1)
        let standard = messageBubbleMaskImage(incoming: false, neighbors: .none).0
        MessageBubbleStyle.apply(MessageBubbleStyle(tokens: ["bubbleRadius": 16, "bubbleRadiusSmall": 6], tail: "tdesktop"))
        XCTAssertEqual(MessageBubbleShape.current, MessageBubbleShape(radius: 16, smallRadius: 6, tail: .tdesktop))
        for incoming in [false, true] {
            let (mask, caps) = messageBubbleMaskImage(incoming: incoming, neighbors: .none)
            XCTAssertFalse(mask === standard)
            XCTAssertEqual(mask.width, 38)
            XCTAssertEqual(mask.height, 32)
            XCTAssertEqual(caps.top, 16)
            XCTAssertEqual(caps.left, incoming ? 21 : 16)
            let pixels = NSBitmapImageRep(cgImage: mask)
            func alpha(_ x: Int, _ y: Int) -> CGFloat {
                pixels.colorAt(x: incoming ? 37 - x : x, y: y)?.alphaComponent ?? -1
            }
            XCTAssertEqual(alpha(31, 31), 1, accuracy: 0.01)
            XCTAssertEqual(alpha(36, 31), 1, accuracy: 0.01)
            XCTAssertEqual(alpha(35, 23), 0, accuracy: 0.01)
            XCTAssertEqual(alpha(33, 20), 0, accuracy: 0.01)
            XCTAssertEqual(alpha(0, 0), 0, accuracy: 0.01)
            let attached = NSBitmapImageRep(cgImage: messageBubbleMaskImage(incoming: incoming, neighbors: .both).0)
            XCTAssertEqual(attached.colorAt(x: incoming ? 37 - 31 : 31, y: 31)?.alphaComponent ?? -1, 0, accuracy: 0.01)
            XCTAssertEqual(attached.colorAt(x: incoming ? 37 - 34 : 34, y: 31)?.alphaComponent ?? -1, 0, accuracy: 0.01)
        }
        let corners = messageBubbleCorners(incoming: false, neighbors: .none, inset: 1)
        XCTAssertEqual(corners.bottomRight, 0)
        XCTAssertEqual(corners.topLeft, 15)
        MessageBubbleStyle.apply(MessageBubbleStyle(tokens: ["bubbleRadius": 12], tail: "none"))
        let (taillessMask, taillessCaps) = messageBubbleMaskImage(incoming: false, neighbors: .none)
        XCTAssertEqual([taillessMask.width, taillessMask.height], [30, 24])
        XCTAssertEqual(taillessCaps.top, 12)
        let tailless = NSBitmapImageRep(cgImage: taillessMask)
        XCTAssertEqual(tailless.colorAt(x: 28, y: 23)?.alphaComponent ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(tailless.colorAt(x: 12, y: 12)?.alphaComponent ?? -1, 1, accuracy: 0.01)
        let generation = MessageBubbleStyle.generation
        MessageBubbleStyle.apply(.standard)
        XCTAssertEqual(MessageBubbleStyle.generation, generation + 1)
        let restored = NSBitmapImageRep(cgImage: messageBubbleMaskImage(incoming: false, neighbors: .none).0)
        XCTAssertEqual(restored.colorAt(x: 32, y: 30)?.alphaComponent ?? -1, 1, accuracy: 0.01)
    }
}
