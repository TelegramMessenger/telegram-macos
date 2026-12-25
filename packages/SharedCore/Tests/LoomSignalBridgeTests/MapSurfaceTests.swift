#if !os(macOS)
import Colors
import Foundation
import LoomCompiler
import LoomCore
import LoomUI
import PlatformServices
@testable import LoomSignalBridge
import XCTest

final class MapSurfaceTests: XCTestCase {
    private struct Tiles: DesktopMapTileTransport {
        func load256RGBA(_ tile: DesktopMapTile, completion: @escaping ([UInt8]?) -> Void) -> PlatformObservation {
            completion([UInt8](repeating: UInt8(tile.x % 200), count: 256 * 256 * 4))
            return PlatformBlockObservation {}
        }
    }

    private final class Pinch: LoomInputEvent {
        let eventKind = LoomEventKind.magnify, eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = [], eventModifiers: LoomModifierFlags = [], eventWindow: LoomHostWindow? = nil
        let locationInWindow = CGPoint(x: 120, y: 100), magnification: CGFloat = 0.5, rawScrollDelta = (x: 0.0, y: 0.0, count: 0), scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0, rotation: Float = 0, timestamp = 0.0, eventNumber = 0, clickCount = 0, hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = false
        let keyCode: UInt16 = 0, isARepeat = false, characters: String? = nil, charactersIgnoringModifiers: String? = nil
    }

    private let place = PlatformCoordinate(latitude: 25.2, longitude: 55.27)!
    private let picture = PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: 16)))!
    private var window: PortableWindow!, previous: PlatformServicing!, previousTiles: DesktopMapView.Tiles!

    override func setUp() {
        super.setUp()
        (previous, previousTiles) = (Platform.current, Platform.mapTiles)
        Platform.install(Platform.headless())
        Platform.mapTiles = { _, _ in Tiles() }
        window = PortableWindow(size: CGSize(width: 300, height: 200))
        window.makeKeyAndOrderFront(nil)
    }

    override func tearDown() {
        window.close()
        window = nil
        Platform.install(previous)
        Platform.mapTiles = previousTiles
        super.tearDown()
    }

    private func open() throws -> (map: PlatformPreviewMap, view: LoomView) {
        let map = try XCTUnwrap(Platform.current.makePreviewMap(showsPitchControl: false, showsBuildings: true)), view = try XCTUnwrap(map.host as? LoomView)
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        window.root.addSubview(view)
        view.layoutSubtreeIfNeeded()
        map.focus(place, span: 0.05, animated: false)
        return (map, view)
    }

    private func whole(_ view: LoomView) throws -> SimpleLayer { try XCTUnwrap(view.subviews.first?.layer?.sublayers?.first) }
    private func layers(_ view: LoomView) throws -> [SimpleLayer] { try XCTUnwrap(whole(view).sublayers) }
    private func tiles(_ view: LoomView) throws -> [SimpleLayer] { try XCTUnwrap(layers(view).first).sublayers?.filter { !$0.isHidden } ?? [] }

    private func covered(_ view: LoomView) throws -> CGFloat {
        try tiles(view).map { $0.frame.intersection(view.bounds) }.filter { !$0.isNull }.reduce(0) { $0 + $1.width * $1.height }
    }

    private func longitude(_ map: PlatformPreviewMap, _ x: CGFloat, _ y: CGFloat) throws -> Double { try XCTUnwrap(map.coordinate(at: CGPoint(x: x, y: y))).longitude }

    private func wait(until isReady: () throws -> Bool) rethrows {
        let limit = Date(timeIntervalSinceNow: 5)
        while try !isReady(), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
    }

    private func send(_ kind: PlatformEventKind, _ x: CGFloat, _ y: CGFloat, scroll: CGFloat = 0) {
        window.sendEvent(DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, scrollingDeltaY: scroll, location: CGPoint(x: x, y: y)))
    }

    func testEveryTileStandsAtItsPlaceWithoutGaps() throws {
        let (map, view) = try open()
        for span in [0.05, 0.013, 0.0021] {
            map.focus(place, span: span, animated: false)
            try wait { try abs(covered(view) - 300 * 200) < 1e-6 && tiles(view).allSatisfy { $0.frame.width < 400 } }
            let corners = try tiles(view).map(\.frame).flatMap { [$0.minX, $0.maxX, $0.minY, $0.maxY] }
            XCTAssertTrue(corners.allSatisfy { abs($0 * 2 - ($0 * 2).rounded()) < 1e-6 }, "\(span)")
            XCTAssertEqual(try covered(view), 300 * 200, accuracy: 1e-6, "\(span)")
            let wide = try longitude(map, 100, 0) - longitude(map, 0, 0)
            for tile in try tiles(view) {
                let count = exp2(log2(36_000 / wide / tile.frame.width).rounded()), column = Int((try longitude(map, tile.frame.midX, tile.frame.midY) + 180) / 360 * count)
                XCTAssertEqual(tile.picture?.pixels.first.map(Int.init), column % 200, "\(span)")
            }
        }
        window.backingScaleFactor = 1.25
        XCTAssertTrue(try tiles(view).allSatisfy { abs($0.frame.minX * 1.25 - ($0.frame.minX * 1.25).rounded()) < 1e-6 && abs($0.frame.maxY * 1.25 - ($0.frame.maxY * 1.25).rounded()) < 1e-6 })
    }

    func testAMapWithoutTilesIsAnEmptyGround() throws {
        Platform.mapTiles = { _, isDark in isDark ? nil : Tiles() }
        let (map, view) = try open()
        try wait { try !tiles(view).isEmpty }
        let day = try XCTUnwrap(whole(view).backgroundColor)
        map.setAppearance(isDark: true)
        XCTAssertTrue(try tiles(view).isEmpty)
        XCTAssertNotEqual(try whole(view).backgroundColor, day)
        XCTAssertEqual(day.alpha, 1)
    }

    func testAPersonMovesAndZoomsTheMap() throws {
        let (map, view) = try open()
        var events: [PlatformMapEvent] = []
        map.onEvent = { events.append($0) }
        let start = try XCTUnwrap(map.coordinate(at: CGPoint(x: 150, y: 100)))
        send(.mouseDown, 150, 100)
        send(.mouseDragged, 120, 100)
        XCTAssertTrue(map.movesUnderPointer)
        send(.mouseUp, 120, 100)
        XCTAssertFalse(map.movesUnderPointer)
        XCTAssertEqual(events, [.regionWillChange, .regionDidChange])
        let moved = try XCTUnwrap(map.coordinate(at: CGPoint(x: 120, y: 100)))
        XCTAssertEqual(moved.longitude, start.longitude, accuracy: 1e-9)
        XCTAssertEqual(moved.latitude, start.latitude, accuracy: 1e-9)
        var wide = try longitude(map, 220, 100) - start.longitude
        let pinch = Pinch()
        for zoom in [{ self.send(.scroll, 120, 100, scroll: 1) }, { self.window.root.hitTest(pinch.locationInWindow)?.magnify(with: pinch) }] {
            zoom()
            XCTAssertEqual(try longitude(map, 120, 100), start.longitude, accuracy: 1e-9)
            let near = try longitude(map, 220, 100) - start.longitude
            XCTAssertLessThan(near, wide * 0.8)
            wide = near
        }
    }

    func testThePinStandsAtItsPlaceAndAnswersAPressAndAScreenReader() throws {
        let (map, view) = try open()
        var presses = 0
        map.setPin(PlatformMapPin(.icon(picture), accessibilityLabel: "Location") { presses += 1 }, at: place)
        let pin = try XCTUnwrap(view.subviews.lazy.compactMap { $0 as? LoomView }.first)
        XCTAssertFalse(pin.isHidden)
        XCTAssertEqual([pin.frame.midX, pin.frame.maxY], [150, 100])
        XCTAssertEqual(pin.shownColor.alpha, 0)
        XCTAssertEqual(pin.accessibility.label, "Location")
        XCTAssertEqual(pin.accessibility.role, "button")
        XCTAssertEqual(pin.hostAccessibilityIsElement?(), true)
        XCTAssertEqual(pin.accessibility.press?(), true)
        send(.mouseDown, 150, 80)
        send(.mouseUp, 150, 80)
        XCTAssertEqual(presses, 2)
        XCTAssertEqual(try layers(view).filter { $0.picture != nil }.map(\.frame), [pin.frame])
    }

    private func assertRound(_ layer: SimpleLayer, _ frame: CGRect, line: UInt = #line) {
        XCTAssertEqual(layer.frame, frame, line: line)
        XCTAssertEqual(layer.shownMask?.frame, CGRect(origin: .zero, size: frame.size), line: line)
        XCTAssertEqual(layer.shownMask?.radius, frame.width / 2, line: line)
        XCTAssertEqual(layer.shownMask?.isInverted, false, line: line)
    }

    func testAPersonIsARoundPictureOnAWhiteRing() throws {
        let (map, view) = try open()
        var show: ((PlatformImage?) -> Void)?
        map.setPin(PlatformMapPin(.avatar { _, shown in show = shown; return PlatformBlockObservation {} }), at: place)
        let portrait = try XCTUnwrap(layers(view).last { !$0.isHidden }), parts = try XCTUnwrap(portrait.sublayers), face = try XCTUnwrap(parts.last)
        XCTAssertEqual(portrait.frame, CGRect(x: 129, y: 79, width: 42, height: 42))
        assertRound(parts[1], CGRect(x: 0, y: 0, width: 42, height: 42))
        assertRound(face, CGRect(x: 1, y: 1, width: 40, height: 40))
        XCTAssertNil(face.picture)
        show?(picture)
        XCTAssertNotNil(face.picture)
    }

    func testTheCornersCutTheWholeMap() throws {
        let (map, view) = try open()
        map.roundCorners(12)
        view.frame.size = CGSize(width: 280, height: 190)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(try whole(view).frame, CGRect(x: 0, y: 0, width: 280, height: 190))
        XCTAssertEqual(try whole(view).cornerRadius, 12)
        XCTAssertTrue(try whole(view).masksToBounds)
        XCTAssertEqual(view.shownColor.alpha, 0)
    }

    func testTheOwnPositionLiesInTheCircleOfItsAccuracy() throws {
        Platform.install(Platform.headless())
        let location = try XCTUnwrap(Platform.current.location as? HeadlessLocation), fix = try XCTUnwrap(PlatformLocationFix(latitude: 25.2, longitude: 55.27, accuracy: 100, date: Date()))
        location.result = .success(fix)
        let (map, view) = try open(), found = expectation(description: "position")
        map.onEvent = { if case .userLocation = $0 { found.fulfill() } }
        wait(for: [found], timeout: 5)
        let shown = try layers(view).dropFirst().filter { !$0.isHidden }
        XCTAssertEqual(shown.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }, [CGPoint(x: 150, y: 100), CGPoint(x: 150, y: 100)])
        let meters = 40_075_016.7 * cos(25.2 * .pi / 180) / 360, width = try longitude(map, 151, 100) - 55.27
        XCTAssertEqual(shown[0].frame.width / 2, 100 / (meters * width), accuracy: 0.01)
        for disc in shown { assertRound(disc, disc.frame) }
    }
}
#endif
