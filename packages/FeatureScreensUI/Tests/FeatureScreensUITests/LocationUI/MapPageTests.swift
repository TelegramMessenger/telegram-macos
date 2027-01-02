import Foundation
import LoomApp
import LoomUI
import LoomCore
import PlatformServices
import XCTest
#if DRAWS_PICTURES
import LoomDesktop
import LoomRenderer
#endif
@testable import FeatureScreensUI

final class MapTestTiles: DesktopMapTileTransport {
    var waiting: [DesktopMapTile: ([UInt8]?) -> Void] = [:], asked: [DesktopMapTile] = [], cancelled: [DesktopMapTile] = []

    func load256RGBA(_ tile: DesktopMapTile, completion: @escaping ([UInt8]?) -> Void) -> PlatformObservation {
        asked.append(tile)
        waiting[tile] = completion
        return PlatformBlockObservation { [weak self] in if self?.waiting.removeValue(forKey: tile) != nil { self?.cancelled.append(tile) } }
    }

    func reply(_ tile: DesktopMapTile, red: UInt8?) {
        waiting.removeValue(forKey: tile)?(red.map { red in (0 ..< 256 * 256 * 4).map { $0 % 4 == 0 ? red : 255 } })
    }
}

final class MapTestTime {
    var now = 100.0, actions: [(due: Double, number: Int, run: () -> Void)] = [], number = 0
    var timing: DesktopMapTiming { DesktopMapTiming(now: { self.now }, after: { self.add($0, $1) }, deliver: { $0() }) }

    private func add(_ seconds: Double, _ run: @escaping () -> Void) -> PlatformObservation {
        number += 1
        let mine = number
        actions.append((now + seconds, mine, run))
        return PlatformBlockObservation { [weak self] in self?.actions.removeAll { $0.number == mine } }
    }

    func advance(_ seconds: Double) {
        now += seconds
        let due = actions.filter { $0.due <= now }
        actions.removeAll { $0.due <= now }
        due.forEach { $0.run() }
    }
}

final class MapPageTests: XCTestCase {
    override func setUp() { super.setUp(); FeatureScreensTestTheme.install() }

    private final class Location: PlatformLocation {
        var requests: [(Result<PlatformLocationFix, PlatformLocationError>) -> Void] = [], cancelled = 0
        func requestFix(accuracy _: PlatformLocationAccuracy, completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) -> PlatformObservation {
            requests.append(completion)
            return PlatformBlockObservation { self.cancelled += 1 }
        }
    }

    private let time = MapTestTime(), tiles = MapTestTiles(), location = Location(), dubai = PlatformCoordinate(latitude: 25.2, longitude: 55.27)!
    private var events: [String] = [], styles: [String] = []

    private func open(focused: Bool = true) throws -> MapPage {
        let map = try XCTUnwrap(MapPage(location: location, timing: time.timing) { [unowned self] style, isDark in
            styles.append("\(style) \(isDark)")
            return style == .satellite ? nil : tiles
        })
        map.host.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        map.onEvent = { [unowned self, weak map] event in
            switch event {
            case .regionWillChange: events.append(map?.movesUnderPointer == true ? "will by hand" : "will")
            case .regionDidChange: events.append("did")
            case .locationDenied: events.append("denied")
            case let .userLocation(fix): events.append("user \(fix.latitude)")
            }
        }
        if focused {
            map.focus(dubai, span: 0.05, animated: false)
            XCTAssertEqual(events, ["will", "did"])
            events = []
        }
        return map
    }

    private func middle(_ map: MapPage) -> PlatformCoordinate? { map.coordinate(at: CGPoint(x: 300, y: 200)) }

    private func assertNear(_ found: PlatformCoordinate?, _ wanted: PlatformCoordinate, line: UInt = #line) {
        XCTAssertEqual(found?.latitude ?? .nan, wanted.latitude, accuracy: 1e-6, line: line)
        XCTAssertEqual(found?.longitude ?? .nan, wanted.longitude, accuracy: 1e-6, line: line)
    }

    private func fix(_ latitude: Double, accuracy: Double = 40) throws -> PlatformLocationFix {
        try XCTUnwrap(PlatformLocationFix(latitude: latitude, longitude: 55.27, accuracy: accuracy, date: Date(timeIntervalSince1970: 0)))
    }

    func testADragMovesThePlaceUnderThePointer() throws {
        let map = try open()
        assertNear(middle(map), dubai)
        let held = try XCTUnwrap(map.coordinate(at: CGPoint(x: 200, y: map.host.isFlipped ? 150 : 250)))
        map.page.handle("dragged", [0, 0, true, false])
        map.page.handle("dragged", [40, 30, false, true])
        assertNear(map.coordinate(at: CGPoint(x: 240, y: map.host.isFlipped ? 180 : 220)), held)
        XCTAssertEqual(events, ["will by hand", "did"])
        XCTAssertFalse(map.movesUnderPointer)
    }

    func testAFocusWithoutAPlaceWaitsForTheUser() throws {
        let map = try open(focused: false)
        map.showsUserLocation = true
        map.focus(nil, span: 0.05, animated: false)
        XCTAssertEqual(events, [])
        location.requests[0](.success(try fix(10)))
        XCTAssertEqual(events, ["user 10.0", "will", "did"])
        XCTAssertEqual(middle(map)?.latitude ?? .nan, 10, accuracy: 1e-6)
        time.advance(15)
        location.requests[1](.success(try fix(10.0001)))
        XCTAssertEqual(events.count, 3)
        time.advance(15)
        location.requests[2](.failure(.unavailable))
        time.advance(15)
        location.requests[3](.success(try fix(11)))
        XCTAssertEqual(events.suffix(1), ["user 11.0"])
        XCTAssertEqual(middle(map)?.latitude ?? .nan, 10, accuracy: 1e-6)
        map.showsUserLocation = false
        XCTAssertEqual(map.page.value(of: "user"), .null)
        time.advance(60)
        XCTAssertEqual(location.requests.count, 4)
    }

    func testAMoveByHandEndsTheWaitForTheUser() throws {
        let map = try open()
        map.showsUserLocation = true
        map.focus(nil, span: 0.05, animated: false)
        map.page.handle("dragged", [0, 0, true, false])
        map.page.handle("dragged", [40, 0, false, true])
        events = []
        location.requests[0](.success(try fix(10)))
        XCTAssertEqual(events, ["user 10.0"])
    }

    func testADeniedLocationIsToldOnceAndNotAskedAgain() throws {
        let map = try open()
        map.showsUserLocation = true
        location.requests[0](.failure(.denied))
        time.advance(60)
        XCTAssertEqual(events, ["denied"])
        XCTAssertEqual(location.requests.count, 1)
        withExtendedLifetime(map) {}
    }

    func testAPinCallsItsPressAndKeepsTheFaceOfAPersonWhoMoves() throws {
        let map = try open(), other = try XCTUnwrap(PlatformCoordinate(latitude: 25.3, longitude: 55.3))
        var pressed = 0, shows: [(PlatformImage?) -> Void] = [], stopped = 0
        let load: PlatformMapPin.AvatarLoader = { _, show in
            shows.append(show)
            return PlatformBlockObservation { stopped += 1 }
        }
        func portrait() -> Value? { if case let .record(pin)? = map.page.value(of: "pin") { return pin["portrait"] } else { return nil } }
        let face = PlatformImage.empty
        map.setPin(PlatformMapPin(.avatar(load), accessibilityLabel: "Alice") { pressed += 1 }, at: dubai)
        XCTAssertEqual(portrait(), .null)
        shows[0](face)
        let name = portrait()
        XCTAssertNotEqual(name, .null)
        map.page.onEvent?("pin", [])
        XCTAssertEqual(pressed, 1)
        map.setPin(PlatformMapPin(.avatar(load)), at: other)
        XCTAssertEqual(portrait(), name)
        XCTAssertEqual(stopped, 1)
        shows[0](nil)
        XCTAssertEqual(portrait(), name)
        map.setPin(PlatformMapPin(.avatar(load)), at: other)
        XCTAssertEqual(portrait(), .null)
        map.setPin(PlatformMapPin(.icon(face)), at: other)
        guard case let .record(pin)? = map.page.value(of: "pin") else { return XCTFail("no pin") }
        XCTAssertNotEqual(pin["icon"], .null)
    }

    private func doubleClick(_ map: MapPage, at point: CGPoint) {
        let window = FeatureTestWindow(CGSize(width: 600, height: 400))
        defer { window.close() }
        window.contentView?.addSubview(map.page.platformView)
        window.makeKeyAndOrderFront(nil)
        settle()
#if DRAWS_PICTURES
        _ = ((map.page.platformView as? any LoomPageView)?.surface as? Screen)?.preparePage(scale: 1)
#endif
        for count in 1 ... 2 { window.click(map.page.platformView, at: point, count: count) }
        settle()
    }

    private func installDesktopInput() throws -> () -> Void {
#if os(macOS)
        return {}
#elseif DRAWS_PICTURES
        let previous = LoomView.makeSurface
        let drawsFrames = RenderWindows.drawsFrames
        DesktopStage.install()
        RenderWindows.drawsFrames = true
        return {
            LoomView.makeSurface = previous
            RenderWindows.drawsFrames = drawsFrames
        }
#else
        throw XCTSkip("A portable page takes the pointer only through the desktop host library")
#endif
    }

    private func settle() {
        let delivered = expectation(description: "delivered")
        DispatchQueue.main.async { DispatchQueue.main.async { DispatchQueue.main.async { delivered.fulfill() } } }
        wait(for: [delivered], timeout: 5)
    }

    func testADoubleClickOnAPressablePinPressesItAndDoesNotZoom() throws {
        let restore = try installDesktopInput()
        defer { restore() }
        for (artwork, point) in [(PlatformMapPin.Artwork.icon(.empty), CGPoint(x: 300, y: 177)), (.avatar(nil), CGPoint(x: 300, y: 200))] {
            events = []
            let map = try open()
            var presses = 0
            map.setPin(PlatformMapPin(artwork, accessibilityLabel: "Place") { presses += 1 }, at: dubai)
            doubleClick(map, at: point)
            XCTAssertEqual(presses, 2)
            XCTAssertEqual(events, [])
            XCTAssertEqual(map.page.value(of: "flying"), .bool(false))
        }
    }

    func testADoubleClickOnAPinWithoutAPressZoomsAroundThePointer() throws {
        let restore = try installDesktopInput()
        defer { restore() }
        let map = try open()
        func place(_ value: Value?) throws -> (x: Double, y: Double, side: Double) {
            guard case let .record(record)? = value, let x = record["x"]?.asDouble, let y = record["y"]?.asDouble, let side = record["side"]?.asDouble else { return (.nan, .nan, .nan) }
            return (x, y, side)
        }
        map.setPin(PlatformMapPin(.icon(.empty)), at: dubai)
        let before = try place(map.page.value(of: "view"))
        doubleClick(map, at: CGPoint(x: 310, y: 177))
        XCTAssertEqual(events, ["will by hand"])
        guard case let .record(flight)? = map.page.value(of: "flight") else { return XCTFail("no zoom") }
        let to = try place(flight["to"])
        XCTAssertEqual(to.side, before.side * 2, accuracy: 1e-6)
        XCTAssertEqual((to.x - before.x) * before.side, 5, accuracy: 1e-6)
        XCTAssertEqual((to.y - before.y) * before.side, -11.5, accuracy: 1e-6)
    }

    func testAStyleWithoutTilesShowsTheStandardMap() throws {
        let map = try open()
        styles = []
        map.style = .satellite
        map.setAppearance(isDark: true)
        map.setAppearance(isDark: true)
        XCTAssertEqual(styles, ["satellite false", "standard false", "satellite true", "standard true"])
        XCTAssertEqual(map.page.value(of: "dark"), .bool(true))
    }

    func testAReleasedMapStopsItsRequests() throws {
        weak var released: MapPage?
        try autoreleasepool {
            let map = try open()
            map.showsUserLocation = true
            released = map
        }
        XCTAssertNil(released)
        XCTAssertEqual(location.cancelled, 1)
    }
}
