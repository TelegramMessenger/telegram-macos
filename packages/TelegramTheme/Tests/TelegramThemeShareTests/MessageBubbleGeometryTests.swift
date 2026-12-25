import Foundation
@testable import TelegramThemeShare
import LoomUI
import XCTest
#if !os(macOS)
import ThemeTestSupport
#endif

final class MessageBubbleGeometryTests: XCTestCase {
    #if !os(macOS)
    override func setUp() {
        LoomPictureBackends.current = BlankInkBackend()
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif

    func testCornersAndTailForEveryNeighborAndDirection() {
        let cases: [(MessageBubbleImageNeighbors, [CGFloat], Bool)] = [
            (.none, [16, 16, 16, 16], true),
            (.both, [16, 8, 16, 8], false),
            (.bottom, [16, 8, 16, 16], true),
            (.side, [16, 16, 8, 8], false),
            (.top(side: true), [16, 16, 8, 8], false),
            (.top(side: false), [16, 16, 16, 8], false),
            (.extracted, [16, 16, 16, 16], false),
        ]
        for (neighbors, radii, tail) in cases {
            for incoming in [false, true] {
                let actual = messageBubbleArguments(shape: .standard, incoming: incoming, neighbors: neighbors)
                let expected = incoming ? [radii[1], radii[0], radii[3], radii[2]] : radii
                XCTAssertEqual([actual.topLeftRadius, actual.topRightRadius, actual.bottomLeftRadius, actual.bottomRightRadius], expected)
                XCTAssertEqual(actual.drawTail, tail)
            }
        }
    }

    func testDesktopTailSquaresOnlyTheTailCorner() {
        let shape = MessageBubbleShape(radius: 16, smallRadius: 6, tail: .tdesktop)
        let outgoing = messageBubbleArguments(shape: shape, incoming: false, neighbors: .none)
        XCTAssertEqual([outgoing.topLeftRadius, outgoing.topRightRadius, outgoing.bottomLeftRadius, outgoing.bottomRightRadius], [16, 16, 16, 0])
        XCTAssertTrue(outgoing.drawTail)
        let incoming = messageBubbleArguments(shape: shape, incoming: true, neighbors: .bottom)
        XCTAssertEqual([incoming.topLeftRadius, incoming.topRightRadius, incoming.bottomLeftRadius, incoming.bottomRightRadius], [6, 16, 0, 16])
        let grouped = messageBubbleArguments(shape: shape, incoming: false, neighbors: .both)
        XCTAssertEqual([grouped.topLeftRadius, grouped.topRightRadius, grouped.bottomLeftRadius, grouped.bottomRightRadius], [16, 6, 16, 6])
        XCTAssertFalse(grouped.drawTail)
        XCTAssertFalse(messageBubbleArguments(shape: MessageBubbleShape(radius: 16, smallRadius: 8, tail: .none), incoming: false, neighbors: .none).drawTail)
        XCTAssertEqual(MessageBubbleShape(radius: 30, smallRadius: 40, tail: .ios), MessageBubbleShape(radius: 24, smallRadius: 24, tail: .ios))
        XCTAssertEqual(MessageBubbleShape(tokens: [:], tail: nil), .standard)
        XCTAssertEqual(MessageBubbleShape(tokens: ["bubbleRadius": 4], tail: "bogus"), MessageBubbleShape(radius: 4, smallRadius: 4, tail: .ios))
    }
}
