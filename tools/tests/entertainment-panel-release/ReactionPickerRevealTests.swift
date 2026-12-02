import AppKit
import QuartzCore
import XCTest
@testable import PanelLifecycle

final class ReactionPickerRevealTests: XCTestCase {
    private let source = CGRect(x: 11, y: 99, width: 290, height: 40)
    private let target = CGRect(x: 0, y: 0, width: 350, height: 300)

    func testMaskAnimatesToTheInstalledFrameWithoutMovingEmojiContent() throws {
        let layer = CALayer()
        layer.anchorPoint = CGPoint(x: 0.25, y: 0.75)
        layer.frame = target
        let installedPosition = layer.position
        ReactionPickerReveal(source: source, target: target).animateMask(on: layer)
        let mask = try XCTUnwrap(layer.mask)
        let geometry = try animation(in: mask)

        XCTAssertEqual(layer.frame, target)
        XCTAssertEqual(layer.position, installedPosition)
        XCTAssertNil(layer.animation(forKey: ReactionPickerReveal.geometryAnimationKey))
        XCTAssertEqual(mask.frame, target)
        XCTAssertEqual(geometry.bounds.first, CGRect(origin: .zero, size: source.size))
        XCTAssertEqual(geometry.bounds.last, target)
        XCTAssertEqual(geometry.positions.first, CGPoint(x: source.midX, y: source.midY))
        XCTAssertEqual(geometry.positions.last, mask.position)
        let heights = geometry.bounds.map(\.height)
        XCTAssertTrue(zip(heights, heights.dropFirst()).allSatisfy { $0 <= $1 })
        XCTAssertLessThan(heights[24], 298)
        XCTAssertGreaterThan(heights[32], 299)
    }

    func testNativeMaterialFollowsTheMaskWithoutShiftingItsBoundsOrigin() throws {
        let content = CALayer()
        content.frame = target
        let material = CALayer()
        material.frame = target
        let reveal = ReactionPickerReveal(source: source, target: target)
        reveal.animateMask(on: content)
        reveal.animateMaterial(on: material)
        let maskAnimation = try animation(in: XCTUnwrap(content.mask))
        let materialAnimation = try animation(in: material)

        XCTAssertEqual(materialAnimation.positions, maskAnimation.positions)
        XCTAssertEqual(materialAnimation.bounds.map(\.size), maskAnimation.bounds.map(\.size))
        XCTAssertTrue(materialAnimation.bounds.allSatisfy { $0.origin == .zero })
        XCTAssertEqual(material.frame, target)
    }

    func testStickerMovesFromTheBarToItsSlotWithoutReplacingTheLayer() throws {
        let bar = CALayer()
        let sticker = CALayer()
        bar.addSublayer(sticker)
        sticker.frame = CGRect(x: 12, y: 8, width: 37, height: 30)
        let playback = CABasicAnimation(keyPath: "contents")
        playback.duration = 1
        sticker.add(playback, forKey: "playback")
        let slot = CALayer()
        slot.bounds = CGRect(x: 0, y: 0, width: 36, height: 30)
        let start = CGRect(x: 16, y: -9, width: 37, height: 30)

        let container = ReactionPickerReveal.moveSticker(sticker, from: start, into: slot)

        XCTAssertTrue(sticker.superlayer === container)
        XCTAssertTrue(container.superlayer === slot)
        XCTAssertEqual(sticker.frame, slot.bounds)
        XCTAssertEqual(sticker.bounds.size, start.size)
        XCTAssertNotNil(sticker.animation(forKey: "playback"))
        let motion = try XCTUnwrap(sticker.animation(forKey: ReactionPickerReveal.geometryAnimationKey) as? CAAnimationGroup)
        let position = try XCTUnwrap(motion.animations?.first as? CABasicAnimation)
        XCTAssertEqual((position.fromValue as? NSValue)?.pointValue, CGPoint(x: start.midX, y: start.midY))
        XCTAssertEqual((position.toValue as? NSValue)?.pointValue, sticker.position)
    }

    func testStickerAlreadyInItsSlotKeepsPlaybackWithoutGeometryAnimation() {
        let slot = CALayer()
        let sticker = CALayer()
        slot.bounds = CGRect(x: 0, y: 0, width: 37, height: 30)
        sticker.bounds = slot.bounds
        let playback = CABasicAnimation(keyPath: "contents")
        playback.duration = 1
        sticker.add(playback, forKey: "playback")

        let container = ReactionPickerReveal.moveSticker(sticker, from: slot.bounds, into: slot)

        XCTAssertTrue(sticker.superlayer === container)
        XCTAssertEqual(sticker.frame, slot.bounds)
        XCTAssertNil(sticker.animation(forKey: ReactionPickerReveal.geometryAnimationKey))
        XCTAssertNotNil(sticker.animation(forKey: "playback"))
    }

    private func animation(in layer: CALayer) throws -> (bounds: [CGRect], positions: [CGPoint]) {
        let group = try XCTUnwrap(layer.animation(forKey: ReactionPickerReveal.geometryAnimationKey) as? CAAnimationGroup)
        XCTAssertEqual(group.duration, 0.3)
        XCTAssertTrue(group.isRemovedOnCompletion)
        let track = try XCTUnwrap(group.animations as? [CAKeyframeAnimation])
        let bounds = try XCTUnwrap(track.first { $0.keyPath == "bounds" }?.values as? [NSValue])
        let positions = try XCTUnwrap(track.first { $0.keyPath == "position" }?.values as? [NSValue])
        XCTAssertEqual(bounds.count, 37)
        XCTAssertEqual(bounds.count, positions.count)
        return (bounds.map(\.rectValue), positions.map(\.pointValue))
    }
}
