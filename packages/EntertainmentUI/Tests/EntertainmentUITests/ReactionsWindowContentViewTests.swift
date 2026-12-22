import Colors
import AppKit
import LoomUI
import XCTest

final class ReactionsWindowContentViewTests: XCTestCase {
    private final class PresentedMask: CALayer {
        override func presentation() -> Self? { self }
    }

    private func host(_ panel: LoomMenuPanel) -> NSView {
        let root = NSView(frame: panel.frame)
        root.addSubview(panel.view)
        return root
    }

    func testCollapsedPanelRoutesHitsToTheRegisteredDestinationOnlyInTheVisibleBody() {
        let content = NSView()
        content.wantsLayer = true
        let destination = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        destination.registerForDraggedTypes([.string])
        content.addSubview(destination)

        let panel = LoomMenuPanel(content: content, backdrop: .veil, dark: false, fill: PlatformColor.clear.cgColor)
        panel.clipsContentHitsToReveal = true
        panel.frame = CGRect(x: 0, y: 0, width: 360, height: 340)
        panel.bodyRect = CGRect(x: 20, y: 20, width: 320, height: 300)
        panel.backdropRect = CGRect(x: 28, y: 32, width: 100, height: 40)
        XCTAssertEqual(content.frame, panel.bodyRect)
        let root = host(panel)
        func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? {
            panel.view.hitTest(panel.view.convert(CGPoint(x: x, y: y), to: root))
        }

        XCTAssertIdentical(hit(44, 48), destination)
        XCTAssertIdentical(hit(150, 120), panel.view)
        XCTAssertIdentical(hit(8, 8), panel.view)

        panel.backdropRect = panel.bodyRect
        XCTAssertIdentical(hit(150, 120), destination)
    }

    func testRevealMaskUsesThePickersOwnCoordinatesRatherThanTheWindowCoordinates() {
        let content = NSView()
        content.wantsLayer = true
        let panel = LoomMenuPanel(content: content, backdrop: .veil, dark: true, fill: PlatformColor.clear.cgColor)
        panel.clipsContentHitsToReveal = true
        panel.frame = CGRect(x: 0, y: 0, width: 360, height: 340)
        panel.bodyRect = CGRect(x: 20, y: 20, width: 320, height: 300)
        panel.backdropRect = panel.bodyRect

        let root = host(panel)
        let visible = CGPoint(x: 25, y: 28)
        let covered = CGPoint(x: 25, y: 130)
        let mask = PresentedMask()
        mask.frame = CGRect(x: 16, y: 22, width: 140, height: 95)
        content.layer?.mask = mask

        XCTAssertIdentical(panel.view.hitTest(content.convert(visible, to: root)), content)
        XCTAssertFalse(panel.view.hitTest(content.convert(covered, to: root)) === content)
        content.layer?.mask = nil
        XCTAssertIdentical(panel.view.hitTest(content.convert(covered, to: root)), content)
    }
}
