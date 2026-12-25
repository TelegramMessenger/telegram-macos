import Foundation
import Colors
import Metal
import LoomUI
@testable import LoomAppKit
import XCTest
@testable import LockdownDialogs

final class ConfirmationParticleRenderingTests: XCTestCase {
    private func makePipeline() throws -> LoomHostedSpritePipeline {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable") }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..")
        let source = try String(contentsOf: root.appendingPathComponent("Resources/shaders/LockdownParticles.metal"), encoding: .utf8)
        let library = try device.makeLibrary(source: source, options: nil)
        return try XCTUnwrap(LoomHostedSpritePipeline(library: library, name: "lockdown"))
    }

    private func mask(_ field: ConfirmationParticleField) -> LoomHostedSpritePipeline.Mask? { field.caption as? LoomHostedSpritePipeline.Mask }

    func testTwoSlidersKeepTheirOwnCaption() throws {
        let shared = try makePipeline()
        let first = ConfirmationParticleField(pipeline: shared)
        let second = ConfirmationParticleField(pipeline: shared)
        let label = LoomCoreTextBackend.Label(input: NSAttributedString(string: "Slide"))
        let rect = CGRect(x: 10, y: 5, width: 48, height: 17)
        first.prepareCaption(label, rect: rect, scale: 2)
        let texture = try XCTUnwrap(mask(first)?.texture)
        XCTAssertNil(second.caption)
        second.prepareCaption(label, rect: CGRect(x: 120, y: 4, width: 130, height: 22), scale: 2)
        XCTAssertEqual(first.caption?.rect, rect)
        XCTAssertTrue(mask(first)?.texture === texture)
        XCTAssertEqual(mask(first)?.texture.width, 96)
        XCTAssertEqual(mask(second)?.texture.width, 260)
    }

    func testMissingPipelineKeepsTheStaticTrack() {
        let field = ConfirmationParticleField(pipeline: nil)
        let track = LoomHostedMetalLayer(sprites: nil, framebufferOnly: false, hasBackdrop: true) { _ in }
        let ash = LoomHostedMetalLayer(sprites: nil) { _ in }
        let frame = ConfirmationParticles().advance(size: CGSize(width: 300, height: 46), progress: 0.25, steps: 1)
        XCTAssertNil(field.present(frame, scale: 2, background: .white, track: track, ash: ash))
    }
}
