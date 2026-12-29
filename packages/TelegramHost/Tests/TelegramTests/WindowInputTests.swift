@testable import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
@testable import TelegramStart
import XCTest

final class WindowInputTests: XCTestCase {
    func testThePressedButtonsFollowTheEventsAndAMoveClearsALostRelease() {
        let input = WindowInput()
        let kinds: [LoomEventKind] = [.primaryDown, .primaryDragged, .secondaryDown, .primaryUp, .otherDown, .secondaryUp, .keyDown, .otherUp, .primaryDown, .moved]
        XCTAssertEqual(kinds.map { input.follow($0); return input.pressedMouseButtons }, [1, 1, 3, 2, 6, 4, 4, 0, 1, 0])
    }

    func testAPressStaysTheCurrentEventUntilSomethingButAMoveHappens() {
        let input = WindowInput(), press = DesktopInputEvent(typeMask: 0, kind: .rightMouseDown, location: CGPoint(x: 81, y: 47))
        let kinds: [LoomEventKind] = [.secondaryDown, .moved, .secondaryDragged, .secondaryUp]
        XCTAssertEqual(kinds.map { kind in
            input.follow(kind, kind == .secondaryDown ? press : DesktopInputEvent(typeMask: 0, location: .zero))
            return input.currentEvent === press
        }, [true, true, true, false])
    }

    func testAMonitorThatPassesAnEventToAnotherWindowHearsItOnce() {
        let usual = Platform.current, size = CGSize(width: 100, height: 100)
        Platform.install(Platform.headless(input: WindowInput.start()))
        defer { Platform.install(usual) }
        let pressed = PortableWindow(size: size), other = PortableWindow(size: size)
        var heard = 0, passed = 0
        other.set(.mouseDown, with: self, priority: .low) { _ in
            passed += 1
            return .invoked
        }
        let monitor = Platform.current.input.monitorLocal(mask: PlatformEventKind.mouseDown.mask) { event in
            heard += 1
            if heard < 5 { other.sendEvent(event) }
            return event
        }
        defer { monitor?.cancel() }
        for presses in 1 ... 2 {
            pressed.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.mouseDown.mask, kind: .mouseDown, hostWindow: pressed, clickCount: 1, location: CGPoint(x: 50, y: 50)))
            XCTAssertEqual([heard, passed], [presses, presses])
        }
    }

    func testAPageWithoutItsClassIsReportedAndDoesNotOpen() throws {
        let usual = LoomScreenConfiguration.missingLibrary, environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        var reported: [String] = []
        defer { LoomScreenConfiguration.missingLibrary = usual }
        LoomScreenConfiguration.missingLibrary = { reported.append($0) }
        let document = try XCTUnwrap(LoomScreenRegistry.entry("settings.general")).source.bundledDocument()
        XCTAssertNil(LoomScreenConfiguration(LoomScreenHeader(id: "host.missing", libraries: ["Nowhere.Page"]), document, LoomScreenArguments(environment: environment)))
        XCTAssertEqual(reported, ["host.missing is bound to Nowhere.Page, which is not a LoomBoundLibrary"])
    }
}
