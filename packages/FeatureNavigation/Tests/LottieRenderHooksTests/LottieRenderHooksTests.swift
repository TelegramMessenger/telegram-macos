import Foundation
import LottieRenderHooks
import XCTest

final class LottieRenderHooksTests: XCTestCase {
    private final class StubRenderer: LottieFrameRenderer {
        var lastIndex: Int32?
        var lastSize: (Int32, Int32, Int32)?
        var shouldSucceed = true
        let totalFrames: Int32

        init(totalFrames: Int32) {
            self.totalFrames = totalFrames
        }

        func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
            lastIndex = index
            lastSize = (width, height, bytesPerRow)
            if shouldSucceed && !pixels.isEmpty {
                pixels[0] = UInt8(truncatingIfNeeded: index)
            }
            return shouldSucceed
        }

        func endFrame() -> Int32 {
            totalFrames
        }
    }

    func testInstallSharedHookAndDefaultRenderFrameWaiting() throws {
        var captured: (Data, Int32?, Int)?
        LottieRenderHooks.install(LottieRenderHooks { data, key, limit in
            captured = (data, key, limit)
            return StubRenderer(totalFrames: 42)
        })

        let payload = Data([1, 2, 3, 4])
        let renderer = try XCTUnwrap(LottieRenderHooks.shared.makeRendererFromData(payload, 7, 128))
        XCTAssertEqual(captured?.0, payload)
        XCTAssertEqual(captured?.1, 7)
        XCTAssertEqual(captured?.2, 128)
        XCTAssertEqual(renderer.endFrame(), 42)

        var buffer = [UInt8](repeating: 0, count: 16)
        XCTAssertTrue(renderer.renderFrameWaiting(with: 5, pixels: &buffer, width: 2, height: 2, bytesPerRow: 8, timeout: 0.25))
        XCTAssertEqual(buffer[0], 5)

        let stub = try XCTUnwrap(renderer as? StubRenderer)
        XCTAssertEqual(stub.lastIndex, 5)
        XCTAssertEqual(stub.lastSize?.0, 2)
        XCTAssertEqual(stub.lastSize?.1, 2)
        XCTAssertEqual(stub.lastSize?.2, 8)

        stub.shouldSucceed = false
        XCTAssertFalse(renderer.renderFrameWaiting(with: 9, pixels: &buffer, width: 2, height: 2, bytesPerRow: 8, timeout: 0.1))
        XCTAssertEqual(stub.lastIndex, 9)
    }
}
