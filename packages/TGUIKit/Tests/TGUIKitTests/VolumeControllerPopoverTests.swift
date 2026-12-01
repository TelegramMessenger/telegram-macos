import AppKit
import XCTest
@testable import TGUIKit

private final class VolumeTestWindow: Window {
    var pointer: NSPoint = .zero

    override var mouseLocationOutsideOfEventStream: NSPoint {
        return pointer
    }
}

final class VolumeControllerPopoverTests: XCTestCase {
    func testVolumePopoverSurfacesPreserveSliderInteraction() throws {
        TGUIKitTestBootstrap.install()
        let previousGlass = System.liquidGlass
        let previousBlur = System.blurEnabled
        defer {
            System.liquidGlass = previousGlass
            System.blurEnabled = previousBlur
        }

        let modes = [(glass: false, blur: false), (glass: false, blur: true)]
            + (System.liquidGlassAvailable ? [(glass: true, blur: true)] : [])
        for mode in modes {
            System.liquidGlass = mode.glass
            System.blurEnabled = mode.blur
            try verifyPopover(glass: mode.glass, blur: mode.blur)
        }
    }

    private func verifyPopover(glass: Bool, blur: Bool) throws {
        let window = VolumeTestWindow(contentRect: NSRect(x: -10000, y: -10000, width: 360, height: 260),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = FlippableView(frame: NSRect(x: 0, y: 0, width: 360, height: 260))
        content.flip = false
        window.contentView = content
        let speaker = Control(frame: NSRect(x: 260, y: 180, width: 40, height: 40))
        content.addSubview(speaker)
        var updates: [CGFloat] = []
        let controller = VolumeControllerPopover(initialValue: 0.8) { updates.append($0) }
        let popover = Popover(controller: controller, static: true, animationMode: .classic)
        controller.popover = popover
        popover.animates = false
        popover.show(for: speaker, edge: .maxY, inset: NSPoint(x: -5, y: -50))
        defer {
            popover.hide()
            window.close()
        }

        XCTAssertTrue(popover.isShown)
        let overlay = try XCTUnwrap(popover.overlay)
        let slider = controller.genericView
        slider.layout()
        XCTAssertEqual(overlay.backgroundColor, .clear)
        XCTAssertEqual(slider.backgroundColor, .clear)
        XCTAssertEqual(slider.bounds.size, NSSize(width: 30, height: 100))
        XCTAssertEqual(slider.value, 0.8)
        XCTAssertTrue(updates.isEmpty)

        let surface = try XCTUnwrap(slider.subviews.first as? LiquidGlassView)
        XCTAssertEqual(surface.frame, slider.bounds)
        XCTAssertEqual(surface.cornerRadius, 15)
        if #available(macOS 26.0, *), glass {
            XCTAssertTrue(surface.effectView is NSGlassEffectView)
        } else if blur {
            XCTAssertTrue(surface.effectView is NSVisualEffectView)
        } else {
            XCTAssertTrue(surface.effectView is View)
        }

        let emptyTrackPoint = NSPoint(x: 3, y: 62)
        XCTAssertTrue(slider.hitTest(slider.convert(emptyTrackPoint, to: overlay)) === slider)
        window.pointer = slider.convert(emptyTrackPoint, to: nil)
        slider.send(event: .Click)
        XCTAssertEqual(slider.value, 0.3, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(updates.last), slider.value, accuracy: 0.0001)

        slider.layout()
        let thumb = try XCTUnwrap(slider.subviews.last as? Control)
        let thumbPoint = NSPoint(x: thumb.frame.midX, y: thumb.frame.midY)
        XCTAssertTrue(slider.hitTest(slider.convert(thumbPoint, to: overlay)) === thumb)
        window.pointer = slider.convert(thumbPoint, to: nil)
        thumb.send(event: .Down)
        window.pointer.y += 19
        thumb.send(event: .MouseDragging)
        thumb.send(event: .Up)
        XCTAssertEqual(slider.value, 0.3 + 19.0 / 60.0, accuracy: 0.0001)

        for (delta, expected): (Int32, CGFloat) in [(200, 1), (-200, 0)] {
            slider.layout()
            let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
            slider.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: scroll)))
            XCTAssertEqual(slider.value, expected)
            XCTAssertEqual(updates.last, expected)
        }

        controller.value = 0
        XCTAssertEqual(slider.value, 0)
        controller.value = 1
        XCTAssertEqual(slider.value, 1)
        XCTAssertEqual(Array(updates.suffix(2)), [0, 1])
    }
}
