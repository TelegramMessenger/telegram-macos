import AppKit
import Metal
@testable import PlatformMac
import XCTest

final class MacCompositorTests: XCTestCase {
    func testLayerRendererDrawsItsRootAndReportsChangesOnce() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("Metal is unavailable") }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor)), bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        let root = MacStillLayer.make()
        root.frame = bounds
        root.backgroundColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let renderer = MacLayerRenderer(root: root, texture: texture, queue: queue)
        XCTAssertTrue(renderer.place(root, in: bounds))
        XCTAssertFalse(renderer.place(root, in: bounds))
        CATransaction.flush()
        XCTAssertTrue(renderer.begin())
        renderer.end(drawing: bounds)
        let fence = try XCTUnwrap(queue.makeCommandBuffer())
        fence.commit()
        fence.waitUntilCompleted()
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: 32, from: MTLRegionMake2D(4, 4, 1, 1), mipmapLevel: 0)
        XCTAssertEqual(pixel, [0, 0, 255, 255])
        XCTAssertFalse(renderer.begin())
        renderer.end()
    }
}
