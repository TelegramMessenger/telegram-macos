import AppKit
import PlatformServices
@testable import PlatformMac
import XCTest

final class MacWidgetStageTests: XCTestCase {
    private let origin = CGPoint(x: -30000, y: -20000)

    private func makeStage() throws -> (stage: MacWidgetStage, number: Int) {
        let content = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let stage = try XCTUnwrap(MacWidgetStage(content: content, origin: origin, canvasSize: CGSize(width: 200, height: 100), scale: 1))
        return (stage, stage.window.windowNumber)
    }

    func testPointerEventsMatchTheirNativeForm() throws {
        let (stage, number) = try makeStage()
        defer { stage.close() }
        let point = CGPoint(x: 12.5, y: 30)
        let cases: [(PlatformEventKind, NSEvent.EventType, Float)] = [
            (.mouseDown, .leftMouseDown, 1), (.mouseDragged, .leftMouseDragged, 1), (.mouseUp, .leftMouseUp, 0), (.mouseMoved, .mouseMoved, 0), (.rightMouseDown, .rightMouseDown, 1),
        ]
        for (kind, type, pressure) in cases {
            let made = try XCTUnwrap(stage.event(PlatformStagePointer(kind, at: point, modifiers: [.shift, .command, .capsLock], clickCount: 2))?.nativeEvent)
            let expected = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [.shift, .command, .capsLock], timestamp: made.timestamp, windowNumber: number, context: nil, eventNumber: 0, clickCount: 2, pressure: pressure))
            XCTAssertEqual(made.type, type)
            XCTAssertEqual(made.locationInWindow, expected.locationInWindow)
            XCTAssertEqual(made.modifierFlags, expected.modifierFlags)
            XCTAssertEqual(made.windowNumber, expected.windowNumber)
            XCTAssertEqual(made.clickCount, expected.clickCount)
            XCTAssertEqual(made.pressure, expected.pressure)
            XCTAssertEqual(made.timestamp, ProcessInfo.processInfo.systemUptime, accuracy: 5)
        }
    }

    func testLeavingIsAnExitEvent() throws {
        let (stage, number) = try makeStage()
        defer { stage.close() }
        let event = try XCTUnwrap(stage.event(PlatformStagePointer(.mouseExited, at: CGPoint(x: 3, y: 4), modifiers: .option, clickCount: 1))?.nativeEvent)
        XCTAssertEqual(event.type, .mouseExited)
        XCTAssertEqual(event.locationInWindow, CGPoint(x: 3, y: 4))
        XCTAssertEqual(event.modifierFlags.intersection(.deviceIndependentFlagsMask), .option)
        XCTAssertEqual(event.windowNumber, number)
        XCTAssertEqual(event.trackingNumber, 0)
    }

    func testKindsWithoutANativePointerMakeNoEvent() throws {
        let (stage, _) = try makeStage()
        defer { stage.close() }
        XCTAssertNil(stage.event(PlatformStagePointer(.other, at: .zero, modifiers: [], clickCount: 1)))
    }

    func testScrollEventsMatchTheirNativeForm() throws {
        let (stage, _) = try makeStage()
        defer { stage.close() }
        let point = CGPoint(x: 20, y: 35), frame = stage.window.frame
        for precise in [true, false] {
            let made = try XCTUnwrap(stage.event(PlatformStageScroll(at: point, deltaX: -3.75, deltaY: 12.5, isPrecise: precise, phase: 2, momentumPhase: 1))?.nativeEvent)
            let source = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 2, wheel1: 13, wheel2: -4, wheel3: 0))
            for (field, value) in [(CGEventField.scrollWheelEventPointDeltaAxis1, 12.5), (.scrollWheelEventPointDeltaAxis2, -3.75), (.scrollWheelEventFixedPtDeltaAxis1, 12.5), (.scrollWheelEventFixedPtDeltaAxis2, -3.75)] {
                source.setDoubleValueField(field, value: value)
            }
            for (field, value) in [(CGEventField.scrollWheelEventScrollPhase, 2), (.scrollWheelEventMomentumPhase, 1), (.scrollWheelEventIsContinuous, precise ? 1 : 0)] as [(CGEventField, Int64)] {
                source.setIntegerValueField(field, value: value)
            }
            let expected = try XCTUnwrap(NSEvent(cgEvent: source))
            XCTAssertEqual(made.type, .scrollWheel)
            XCTAssertEqual(made.scrollingDeltaX, expected.scrollingDeltaX)
            XCTAssertEqual(made.scrollingDeltaY, expected.scrollingDeltaY)
            XCTAssertNotEqual(made.scrollingDeltaX, 0)
            XCTAssertNotEqual(made.scrollingDeltaY, 0)
            XCTAssertEqual(made.hasPreciseScrollingDeltas, precise)
            XCTAssertEqual(made.phase, expected.phase)
            XCTAssertEqual(made.momentumPhase, expected.momentumPhase)
            let location = try XCTUnwrap(made.cgEvent?.location)
            XCTAssertEqual(location.x, frame.minX + point.x, accuracy: 0.01)
            XCTAssertEqual(location.y, (Platform.current.screens.primary?.frame.height ?? 0) - (frame.minY + point.y), accuracy: 0.01)
        }
    }

    func testAPortableColorKeepsItsComponents() {
        let native = PlatformColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.35).nsColor
        XCTAssertEqual(native.cgColor, NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.35).cgColor)
    }

    func testALayerIsItsOwnNativeSurface() {
        let layer = MacStillLayer.make()
        XCTAssertTrue((layer as PlatformSurface).nativeLayer === layer)
    }
}
