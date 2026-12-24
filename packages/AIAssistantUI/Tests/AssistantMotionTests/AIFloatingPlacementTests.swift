import PlatformServices
import XCTest
@testable import AssistantMotion

final class AIFloatingPlacementTests: XCTestCase {
    private final class Screens: PlatformScreens {
        let all: [PlatformScreen]
        var main: PlatformScreen? { all.first }
        init(_ all: [PlatformScreen]) { self.all = all }
        func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    }

    private static func screen(_ id: UInt32, _ frame: CGRect, top: CGFloat = 25, bottom: CGFloat = 0) -> PlatformScreen {
        PlatformScreen(displayID: id, frame: frame, visibleFrame: CGRect(x: frame.minX, y: frame.minY + bottom, width: frame.width, height: frame.height - top - bottom), backingScaleFactor: 2)
    }

    private let size = CGSize(width: 56, height: 56)
    private let primary = screen(1, CGRect(x: 0, y: 0, width: 1440, height: 900))
    private let secondary = screen(2, CGRect(x: -1920, y: -300, width: 1920, height: 1080))
    private let onSecondary = CGRect(x: -1000, y: 0, width: 800, height: 600)

    func testRestoredOverlayIsReachable() {
        let menuBarHidden = Self.screen(1, primary.frame, top: 0), dockShown = Self.screen(1, primary.frame, top: 38, bottom: 80)
        let cases: [(name: String, screens: [PlatformScreen], saved: UInt32?, window: CGRect?, id: UInt32, space: CGRect)] = [
            ("negative coordinates", [primary, secondary], 2, nil, 2, CGRect(x: -1920, y: -300, width: 1920, height: 1055)),
            ("saved display wins over the window", [primary, secondary], 1, onSecondary, 1, CGRect(x: 0, y: 0, width: 1440, height: 875)),
            ("disconnected display uses the window", [primary, secondary], 3, onSecondary, 2, CGRect(x: -1920, y: -300, width: 1920, height: 1055)),
            ("disconnected display and window use main", [primary], 2, onSecondary, 1, CGRect(x: 0, y: 0, width: 1440, height: 875)),
            ("menu bar hidden", [menuBarHidden], 1, nil, 1, CGRect(x: 0, y: 0, width: 1440, height: 900)),
            ("taller menu bar and dock", [dockShown], 1, nil, 1, CGRect(x: 0, y: 0, width: 1440, height: 862)),
        ]
        for item in cases {
            let screen = AIFloatingPlacement.screen(in: Screens(item.screens), saved: item.saved, near: item.window)
            let space = screen.map(AIFloatingPlacement.space(on:)) ?? .zero
            XCTAssertEqual(screen?.displayID, item.id, item.name)
            XCTAssertEqual(space, item.space, item.name)
            let local = CGRect(origin: .zero, size: space.size)
            for flipped in [false, true] {
                for saved in [nil, [52, 108], [1868, 1003], [9000, 9000], [-500, -500]] as [[Double]?] {
                    let point = AIFloatingPlacement.restored(saved, in: local, size: size, flipped: flipped)
                    let center = AIFloatingPlacement.toScreen(point, window: space, bounds: local, flipped: flipped)
                    XCTAssertTrue(space.insetBy(dx: 44, dy: 44).insetBy(dx: -0.001, dy: -0.001).contains(center), "\(item.name) \(center)")
                    let reopened = AIFloatingPlacement.saved(point, in: local, flipped: flipped)
                    XCTAssertEqual(AIFloatingPlacement.restored(reopened, in: local, size: size, flipped: flipped), point, item.name)
                }
            }
        }
        XCTAssertNil(AIFloatingPlacement.screen(in: Screens([]), saved: 1, near: onSecondary))
    }

    func testRestoredSavedPositionRequiresFinitePair() {
        let spaces = [
            CGRect(x: 0, y: 0, width: 1440, height: 875),
            CGRect(x: -1920, y: -300, width: 1920, height: 1055),
        ]
        let malformed: [[Double]] = [
            [],
            [80],
            [80, 30, 12],
            [.nan, 30],
            [80, .nan],
            [.infinity, 30],
            [80, -.infinity],
            [.nan, .nan],
        ]
        for space in spaces {
            for flipped in [false, true] {
                let fallback = AIFloatingPlacement.restored(nil, in: space, size: size, flipped: flipped)
                XCTAssertTrue(space.contains(fallback))
                for saved in malformed {
                    XCTAssertEqual(AIFloatingPlacement.restored(saved, in: space, size: size, flipped: flipped), fallback, "\(saved)")
                }
                let valid = AIFloatingPlacement.restored([44, flipped ? 44 : 1011], in: space, size: size, flipped: flipped)
                let reopened = AIFloatingPlacement.saved(valid, in: space, flipped: flipped)
                XCTAssertEqual(AIFloatingPlacement.restored(reopened, in: space, size: size, flipped: flipped), valid)
            }
        }
    }

    func testPointerHitsTheBubbleAfterADisplayChange() {
        let shorter = Self.screen(2, secondary.frame, top: 120)
        for (before, after) in [(secondary, primary), (primary, secondary), (secondary, shorter)] {
            for flipped in [false, true] {
                let old = CGRect(origin: .zero, size: AIFloatingPlacement.space(on: before).size)
                let space = AIFloatingPlacement.space(on: after), local = CGRect(origin: .zero, size: space.size)
                var physics = AIFloatingPhysics(position: AIFloatingPlacement.restored([44, flipped ? 44 : 1011], in: old, size: size, flipped: flipped))
                physics.settle(in: local, size: size, margin: AIFloatingPlacement.margin)
                let center = physics.target ?? physics.position
                let compact = AIFloatingViewport.rect(.init(space: local, bubbleCenter: center, soap: false, panel: nil, animating: false))
                for viewport in [local, compact] {
                    let window = AIFloatingViewport.screenFrame(viewport, space: space, flipped: flipped)
                    let pointer = AIFloatingPlacement.toScreen(center, window: window, bounds: viewport, flipped: flipped)
                    XCTAssertTrue(after.frame.contains(pointer) && window.contains(pointer))
                    XCTAssertEqual(pointer, CGPoint(x: space.minX + center.x, y: flipped ? space.maxY - center.y : space.minY + center.y))
                    XCTAssertEqual(AIFloatingPlacement.fromScreen(pointer, window: window, bounds: viewport, flipped: flipped), center)
                }
            }
        }
    }

    func testPanelStaysInsideTheSpace() {
        let space = CGRect(x: 0, y: 0, width: 1440, height: 875), panel = CGSize(width: 380, height: 660)
        let cases: [(center: CGPoint, origin: CGPoint)] = [
            (CGPoint(x: 1396, y: 44), CGPoint(x: 1044, y: 16)), (CGPoint(x: 44, y: 831), CGPoint(x: 16, y: 199)),
            (CGPoint(x: 720, y: 437), CGPoint(x: 692, y: 199)), (CGPoint(x: -900, y: 2000), CGPoint(x: 16, y: 199)),
        ]
        for item in cases {
            XCTAssertEqual(AIFloatingPlacement.panel(panel, at: item.center, half: 28, in: space), CGRect(origin: item.origin, size: panel))
        }
    }
}
