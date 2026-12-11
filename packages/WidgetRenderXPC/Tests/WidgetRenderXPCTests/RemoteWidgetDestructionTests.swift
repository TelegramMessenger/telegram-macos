import AppKit
import CoreVideo
import IOSurface
import QuartzCore
import XCTest
@testable import WidgetRenderXPC

final class RemoteWidgetDestructionTests: XCTestCase {
    private var listener: NSXPCListener!

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        listener = NSXPCListener.anonymous()
        listener.resume()
    }

    override func tearDown() {
        listener.invalidate()
        super.tearDown()
    }

    private func makeRenderer() -> RemoteWidgetRenderer {
        return RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: listener.endpoint), theme: "light", width: 32, selectsTextByDefault: false)
    }

    private func makeSurface() -> IOSurface {
        return MemorySurface()
    }

    private func drain(until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(1)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func testDestroyReleasesShownSurfaceAndClearsContentWithoutAnimation() throws {
        let renderer = makeRenderer()
        let view = try XCTUnwrap(renderer.view as? RemoteWidgetView)
        weak var shown: IOSurface?
        autoreleasepool {
            let surface = makeSurface()
            shown = surface
            renderer.receiver.surface(0, surface: surface)
            renderer.receiver.frame(1, slot: 0, width: 32, height: 32, top: 0, sizes: 0)
            drain(until: { renderer.framesShown == 1 })
            XCTAssertTrue(renderer.shownSurface === surface)
            XCTAssertNotNil(view.content.contents)
        }
        let action = CountingAction()
        view.content.actions = ["contents": action]
        renderer.destroy()
        XCTAssertNil(renderer.shownSurface)
        XCTAssertNil(view.content.contents)
        XCTAssertNil(renderer.snapshot())
        XCTAssertEqual(action.runs, 0)
        CATransaction.flush()
        drain(until: { shown == nil })
        XCTAssertNil(shown)
        renderer.destroy()
        XCTAssertNil(view.content.contents)
    }

    func testDestroyDropsPendingAndLateSurfaces() throws {
        let renderer = makeRenderer()
        weak var pending: IOSurface?
        autoreleasepool {
            let surface = makeSurface()
            pending = surface
            renderer.receiver.surface(0, surface: surface)
            renderer.receiver.frame(1, slot: 0, width: 32, height: 32, top: 0, sizes: 0)
            renderer.destroy()
        }
        XCTAssertNil(pending)
        weak var late: IOSurface?
        autoreleasepool {
            let surface = makeSurface()
            late = surface
            renderer.receiver.surface(1, surface: surface)
        }
        XCTAssertNil(late)
        drain(until: { renderer.receiver.budget.pending.blocks == 0 })
        XCTAssertEqual(renderer.framesShown, 0)
        XCTAssertEqual(renderer.heldSurfaces, 0)
    }

    func testResetAndVisibilityKeepTheShownSurface() throws {
        let renderer = makeRenderer()
        defer { renderer.destroy() }
        let surface = makeSurface()
        let view = try XCTUnwrap(renderer.view as? RemoteWidgetView)
        renderer.receiver.surface(0, surface: surface)
        renderer.receiver.frame(1, slot: 0, width: 32, height: 32, top: 0, sizes: 0)
        drain(until: { renderer.framesShown == 1 })
        renderer.receiver.reset()
        drain(until: { renderer.surfaceResets == 1 })
        XCTAssertEqual(renderer.heldSurfaces, 0)
        XCTAssertTrue(renderer.shownSurface === surface)
        XCTAssertTrue((view.content.contents as? IOSurface) === surface)
        renderer.setVisible(false)
        renderer.setVisible(true)
        XCTAssertTrue(renderer.shownSurface === surface)
        XCTAssertTrue((view.content.contents as? IOSurface) === surface)
        XCTAssertNotNil(renderer.snapshot())
    }

    private final class MemorySurface: IOSurface, @unchecked Sendable {
        private let bytes = UnsafeMutableRawPointer.allocate(byteCount: 4096, alignment: 16)

        override init() {
            super.init()
            bytes.initializeMemory(as: UInt8.self, repeating: 0, count: 4096)
        }

        required init?(coder: NSCoder) {
            return nil
        }

        deinit {
            bytes.deallocate()
        }

        override var width: Int { 32 }
        override var height: Int { 32 }
        override var allocationSize: Int { 4096 }
        override var bytesPerRow: Int { 128 }
        override var bytesPerElement: Int { 4 }
        override var pixelFormat: OSType { kCVPixelFormatType_32BGRA }
        override var planeCount: Int { 0 }
        override func removeAllAttachments() {}
        override func setAttachment(_ anObject: any Sendable, forKey key: String) {}
        override var baseAddress: UnsafeMutableRawPointer { bytes }
        override var description: String { "MemorySurface" }
        override var debugDescription: String { description }

        override func lock(options: IOSurfaceLockOptions, seed: UnsafeMutablePointer<UInt32>?) -> kern_return_t {
            return KERN_SUCCESS
        }

        override func unlock(options: IOSurfaceLockOptions, seed: UnsafeMutablePointer<UInt32>?) -> kern_return_t {
            return KERN_SUCCESS
        }
    }

    private final class CountingAction: NSObject, CAAction {
        var runs = 0

        func run(forKey event: String, object anObject: Any, arguments dict: [AnyHashable: Any]?) {
            runs += 1
        }
    }
}
