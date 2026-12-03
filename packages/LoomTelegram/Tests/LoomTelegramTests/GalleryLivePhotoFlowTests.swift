import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomUI
import LoomTelegram

final class GalleryLivePhotoFlowTests: XCTestCase {
    func testBadgeKeepsItsGeometryAndUsesPlaybackStateFromTheHost() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("GalleryUI/Sources/GalleryUI/Loom/gallery.live_photo.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, trust: .app)

        for label in ["LIVE", "ДВИЖЕНИЕ"] {
            let context = LoomUIContext(theme: .dark, localize: { _ in label })
            let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 200, height: 30), trust: .app)
            let size = LoomMenuLayout.naturalSize(view)
            view.setFrameSize(size)
            view.updateNow()

            let badge = try XCTUnwrap(view.element(id: "livePhotoBadge"))
            let title = try XCTUnwrap(view.element(id: "livePhotoTitle"))
            XCTAssertEqual(size.height, 30)
            XCTAssertEqual(view.absoluteFrame(title).origin, CGPoint(x: 28, y: 8))
            XCTAssertEqual(title.style.text, label)
            XCTAssertEqual(badge.style.accessibilityLabel, label)
            XCTAssertEqual(badge.style.accessibilityRole, "button")
            XCTAssertEqual(badge.style.pressScale, 1.03, accuracy: 0.001)

            let icon = try XCTUnwrap(view.element(id: "livePhotoIcon"))
            XCTAssertEqual(view.absoluteFrame(icon), CGRect(x: 8, y: 7, width: 16, height: 16))
            XCTAssertEqual(icon.style.image, "galleryLivePhoto:play")

            var actions: [String] = []
            view.onEmit = { event, _ in actions.append(event) }
            view.runtime.perform(action: try XCTUnwrap(badge.style.onTap), on: badge)
            XCTAssertEqual(actions, ["toggle"])
            XCTAssertEqual(icon.style.image, "galleryLivePhoto:play")

            _ = view.handle("playback", [.bool(true)])
            view.updateNow()
            XCTAssertEqual(view.element(id: "livePhotoIcon")?.style.image, "galleryLivePhoto:playing")
            XCTAssertEqual(LoomMenuLayout.naturalSize(view), size)

            _ = view.handle("playback", [.bool(false)])
            view.updateNow()
            XCTAssertEqual(view.element(id: "livePhotoIcon")?.style.image, "galleryLivePhoto:play")
            XCTAssertEqual(actions, ["toggle"])
        }
    }
}
