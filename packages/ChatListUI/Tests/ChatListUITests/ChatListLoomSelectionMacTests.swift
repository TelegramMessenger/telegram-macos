import AppKit
import LoomCore
import LoomUI
import TelegramCore
import XCTest
@testable import ChatListUI

final class ChatListLoomSelectionMacTests: XCTestCase {
    func testUploadProgressKeepsItsLayerAndItsAnimation() throws {
        UITestBootstrap.install()
        let peer = ChatListLoomBench.sampleUsers(1)[0]
        let list = try KeyboardList(selected: 1, height: 280), view = list.view
        list.show(.uploadingFile(progress: 1), of: peer)
        let first = try XCTUnwrap(view.element(id: "chatlist-activity:chat-1"))
        let bar = try XCTUnwrap(first.keyframed.first), barLayer = try XCTUnwrap(bar.renderObject as? CALayer)
        XCTAssertNotNil(barLayer.animation(forKey: "loom.kf.x"))
        for progress: Int32 in [15, 50, 98] { list.show(.uploadingFile(progress: progress), of: peer) }
        XCTAssertTrue(bar.renderObject as? CALayer === barLayer && barLayer.superlayer != nil)
        list.show(.recordingVoice, of: peer)
        let recording = try XCTUnwrap(view.element(id: "chatlist-activity:chat-1"))
        XCTAssertTrue(recording.keyframed.contains { ($0.renderObject as? CALayer)?.animation(forKey: "loom.kf.width") != nil })
    }

    func testARowFollowsTheTrackpadAndStaysOpen() throws {
        let swipeList = try KeyboardList(selected: 2, height: 700, swipeable: true), sview = swipeList.view
        sview.revealScrollInverted = { true }
        let row = try XCTUnwrap(sview.element(id: "chat-1")), layer = try XCTUnwrap(row.renderObject as? CALayer)
        let frame = sview.absoluteFrame(row), point = CGPoint(x: frame.midX, y: frame.midY)
        func wheel(_ phase: Int64, x: Int32 = 0, y: Int32 = 0, momentum: Int64 = 0) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        sview.scrollWheel(with: try wheel(1), at: point)
        var translation: CGFloat = 0
        for (x, y) in [(Int32(-17), Int32(3)), (-24, -30), (-8, 4), (-12, -2), (9, 3)] {
            let event = try wheel(2, x: x, y: y); translation += event.scrollingDeltaX
            sview.scrollWheel(with: event, at: point)
            XCTAssertEqual(layer.transform.m41, translation, accuracy: 0.01); XCTAssertEqual(swipeList.scroll.scrollOffset.y, 0)
        }
        sview.scrollWheel(with: try wheel(4), at: point)
        for phase in [Int64(1), 2, 3] { sview.scrollWheel(with: try wheel(0, x: -4, y: -20, momentum: phase), at: point) }
        XCTAssertTrue(sview.isRevealOpen); XCTAssertEqual(swipeList.scroll.scrollOffset.y, 0)
    }
}
