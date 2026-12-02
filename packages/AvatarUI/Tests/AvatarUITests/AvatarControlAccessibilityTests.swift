import XCTest
import Cocoa
import LoomNative
import AvatarUI

final class AvatarControlAccessibilityTests: XCTestCase {
    private var window: NSWindow!

    override func setUp() {
        super.setUp()
        AvatarTestTheme.install()
        TGUIKitAccessibility.isEnabled = true
        window = NSWindow(contentRect: NSMakeRect(0, 0, 200, 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    override func tearDown() {
        window.close()
        window = nil
        super.tearDown()
    }

    private func makeAvatar() -> AvatarControl {
        let avatar = AvatarControl(font: .systemFont(ofSize: 12))
        avatar.frame = NSMakeRect(20, 20, 40, 40)
        window.contentView?.addSubview(avatar)
        return avatar
    }

    func testUnlabeledAvatarStaysHidden() {
        let avatar = makeAvatar()
        avatar.set(handler: { _ in }, for: .Click)
        XCTAssertFalse(avatar.isAccessibilityElement(), "avatars inside rows must not split the row into extra elements")
    }

    func testLabeledAvatarWithHandlerIsAPressableButton() {
        let avatar = makeAvatar()
        avatar.setAccessibilityLabel("Photo of Mike")
        var events: [NSEvent] = []
        avatar.set(handler: { control in
            if let event = control.interactionEvent {
                events.append(event)
            }
        }, for: .Click)
        XCTAssertTrue(avatar.isAccessibilityElement())
        XCTAssertEqual(avatar.accessibilityRole(), .button)
        XCTAssertEqual(avatar.accessibilityLabel(), "Photo of Mike")
        XCTAssertTrue(avatar.accessibilityPerformPress())
        XCTAssertEqual(events.count, 1, "the avatar menu needs a click event even when VoiceOver presses it")
        let point = avatar.convert(events.first?.locationInWindow ?? .zero, from: nil)
        XCTAssertEqual(point.x, 20, accuracy: 0.5)
        XCTAssertEqual(point.y, 20, accuracy: 0.5)
    }

    func testLabeledAvatarWithoutHandlerIsAnImage() {
        let avatar = makeAvatar()
        avatar.setAccessibilityLabel("Photo of Mike")
        XCTAssertEqual(avatar.accessibilityRole(), .image)
        XCTAssertFalse(avatar.isAccessibilitySelectorAllowed(#selector(NSAccessibilityProtocol.accessibilityPerformPress)))
    }
}
