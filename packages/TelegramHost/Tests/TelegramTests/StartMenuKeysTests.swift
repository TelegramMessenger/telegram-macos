import LoomCore
import LoomSignalBridge
@testable import TelegramStart
import XCTest

final class StartMenuKeysTests: XCTestCase {
    private final class Press: LoomInputEvent {
        var eventKind = LoomEventKind.keyDown
        weak var eventWindow: LoomHostWindow?
        var eventPhase: LoomEventPhase = []
        var eventMomentum: LoomEventPhase = []
        var eventModifiers: LoomModifierFlags = []
        var rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
        var timestamp: TimeInterval = 0
        var locationInWindow = CGPoint.zero
        var eventNumber = 0, clickCount = 0
        var deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
        var hasPreciseScrollingDeltas = false, isDirectionInvertedFromDevice = false
        var magnification: CGFloat = 0, rotation: Float = 0
        var keyCode: UInt16 = 0
        var isARepeat = false
        var characters: String?, charactersIgnoringModifiers: String?
    }

    func testTheKeysOfTheMacMenuBarWorkWithControl() throws {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        var done: [String] = []
        StartMenuKeys.install(in: window, quit: { done.append("quit") }, minimize: { done.append("minimize") }, settings: { done.append("settings") })
        window.makeKeyAndOrderFront(nil)
        for (name, modifiers) in [("q", LoomModifierFlags.command), ("m", .command), (",", .command), ("q", []), ("q", [.command, .shift])] {
            let press = Press()
            (press.keyCode, press.eventModifiers) = (try XCTUnwrap(LoomKeyNames.code(of: name)), modifiers)
            _ = window.send(press)
        }
        XCTAssertEqual(done, ["quit", "minimize", "settings"])
    }
}
