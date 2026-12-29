import AppKit
@testable import LoomUI
import TelegramCore
import XCTest
@testable import ChatListUI

final class ChatListLoomSelectionMacTests: XCTestCase {
    func testUploadProgressKeepsItsLayerAndItsAnimation() throws {
        TestTheme.scaledOnce
        let peer = EnginePeer(ChatListLoomBench.sampleUsers(1)[0]), list = try KeyboardList(selected: 1, height: 280), view = list.view
        list.show(.uploadingFile(progress: 1), of: peer)
        let id = "chatlist-activity:chat-1", first = try XCTUnwrap(view.element(id: id))
        func pieces(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(pieces) }
        func layers() -> [CALayer] { view.attachmentLayers(id: id).flatMap(pieces) }
        let barLayer = try XCTUnwrap(layers().first { $0.animation(forKey: "transform.translation.x") is CAKeyframeAnimation })
        for progress: Int32 in [15, 50, 98] { list.show(.uploadingFile(progress: progress), of: peer) }
        XCTAssertTrue(view.element(id: id) === first && layers().contains { $0 === barLayer } && barLayer.superlayer != nil)
        list.show(.recordingVoice, of: peer)
        _ = try XCTUnwrap(view.element(id: id))
        let fades = layers().compactMap { $0.animation(forKey: "opacity") as? CAKeyframeAnimation }
        XCTAssertEqual(fades.count, 3)
        XCTAssertTrue(fades.allSatisfy { abs($0.duration - 0.7) < 0.001 && $0.repeatCount > 1 })
        let changes = try fades.map { try XCTUnwrap($0.values?.last as? Double) - XCTUnwrap($0.values?.first as? Double) }
        XCTAssertTrue(changes.contains { $0 > 0.9 } && changes.contains { $0 < -0.9 })
    }

    func testARowFollowsTheTrackpadAndStaysOpen() throws {
        let swipeList = try KeyboardList(selected: 2, height: 700, swipeable: true), sview = swipeList.view
        sview.revealScrollInverted = { true }
        let row = try XCTUnwrap(sview.element(id: "chat-1")), frame = sview.rect(of: row), point = CGPoint(x: frame.midX, y: frame.midY)
        func wheel(_ phase: Int64, x: Int32 = 0, y: Int32 = 0, momentum: Int64 = 0) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        sview.scrollWheel(with: try wheel(1), at: point)
        var translation: CGFloat = 0, layer: CALayer?
        for (x, y) in [(Int32(-17), Int32(3)), (-24, -30), (-8, 4), (-12, -2), (9, 3)] {
            let event = try wheel(2, x: x, y: y); translation += event.scrollingDeltaX
            sview.scrollWheel(with: event, at: point)
            if layer == nil { layer = sview.rustPage?.heldLayer(of: row) }
            XCTAssertEqual(try XCTUnwrap(layer).transform.m41, translation, accuracy: 0.01); XCTAssertEqual(swipeList.scroll.scrollOffset.y, 0)
        }
        sview.scrollWheel(with: try wheel(4), at: point)
        for phase in [Int64(1), 2, 3] { sview.scrollWheel(with: try wheel(0, x: -4, y: -20, momentum: phase), at: point) }
        XCTAssertTrue(sview.isRevealOpen); XCTAssertEqual(swipeList.scroll.scrollOffset.y, 0)
    }
}
