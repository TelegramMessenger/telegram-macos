import Foundation
@testable import PlatformServices
import XCTest

final class DesktopMapViewTests: XCTestCase {
    private final class Clock {
        private final class Entry { let time: Double, action: () -> Void; init(_ time: Double, _ action: @escaping () -> Void) { (self.time, self.action) = (time, action) } }
        private var entries: [Entry] = []
        var now = 100.0
        var timing: DesktopMapTiming {
            DesktopMapTiming(now: { self.now }, after: { seconds, action in
                let entry = Entry(self.now + seconds, action)
                self.entries.append(entry)
                return PlatformBlockObservation { self.entries.removeAll { $0 === entry } }
            }, deliver: { $0() })
        }

        func run(_ seconds: Double) {
            let end = now + seconds
            while let next = entries.filter({ $0.time <= end }).min(by: { $0.time < $1.time }) {
                entries.removeAll { $0 === next }
                now = max(now, next.time)
                next.action()
            }
            now = end
        }
    }

    private final class Tiles: DesktopMapTileTransport {
        var waiting: [DesktopMapTile: ([UInt8]?) -> Void] = [:], asked: [DesktopMapTile] = [], cancelled: [DesktopMapTile] = [], answers = true
        static let picture = [UInt8](repeating: 255, count: 256 * 256 * 4)

        func load256RGBA(_ tile: DesktopMapTile, completion: @escaping ([UInt8]?) -> Void) -> PlatformObservation {
            asked.append(tile)
            if answers { completion(Self.picture) } else { waiting[tile] = completion }
            return PlatformBlockObservation {
                guard self.waiting.removeValue(forKey: tile) != nil else { return }
                self.cancelled.append(tile)
                completion(nil)
            }
        }

        func reply(_ tile: DesktopMapTile, _ bytes: [UInt8]?) { waiting.removeValue(forKey: tile)?(bytes) }
    }

    private final class Host: PlatformHost {
        var frame: CGRect { didSet { changed?() } }
        private var changed: (() -> Void)?
        let isFlipped: Bool
        init(_ size: CGSize, isFlipped: Bool) { (frame, self.isFlipped) = (CGRect(origin: .zero, size: size), isFlipped) }
        var bounds: CGRect { frame }
        var exposedBounds: CGRect { frame }
        var isConcealed: Bool { false }
        var isHidden = false
        var alphaValue: CGFloat = 1
        var hostWindow: PlatformWindow? { nil }
        var parentHost: PlatformHost? { nil }
        var subhosts: [PlatformHost] { [] }
        func isWithin(_ ancestor: PlatformHost) -> Bool { self === ancestor }
        func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { point }
        func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
        func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect }
        func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
        func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
        func removeFromSuperview() {}
        func deliver(_ event: PlatformInputEvent) {}
        func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation {
            self.changed = changed
            return PlatformBlockObservation { self.changed = nil }
        }
    }

    private final class Surface: DesktopMapSurface {
        let content: Host
        var host: PlatformHost { content }
        var onInput: ((PlatformInputEvent, CGPoint) -> Void)?
        var onMagnify: ((CGFloat, CGPoint) -> Void)?
        var onPressPin: (() -> Void)?, onScaleChange: (() -> Void)?
        var scale: CGFloat = 2 { didSet { onScaleChange?() } }
        var scene: DesktopMapScene? { didSet { shows += 1 } }
        var label: String?, isDark = false, radius: CGFloat = 0, shows = 0
        init(_ size: CGSize, isFlipped: Bool = true) { content = Host(size, isFlipped: isFlipped) }
        func show(_ scene: DesktopMapScene) { self.scene = scene }
        func setAccessibilityLabel(_ label: String) { self.label = label }
        func setAppearance(isDark: Bool) { self.isDark = isDark }
        func roundCorners(_ radius: CGFloat) { self.radius = radius }

        func send(_ kind: PlatformEventKind, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1, scroll: CGPoint = .zero, precise: Bool = false, modifiers: DesktopKeyModifiers = []) {
            let point = CGPoint(x: x, y: y)
            onInput?(DesktopInputEvent(typeMask: kind.mask, kind: kind, clickCount: clicks, scrollingDeltaX: scroll.x, scrollingDeltaY: scroll.y, hasPreciseScrollingDeltas: precise, modifiers: modifiers, location: point), point)
        }
    }

    private final class Location: PlatformLocation {
        var requests: [(Result<PlatformLocationFix, PlatformLocationError>) -> Void] = [], cancelled = 0
        func requestFix(accuracy: PlatformLocationAccuracy, completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) -> PlatformObservation {
            requests.append(completion)
            return PlatformBlockObservation { self.cancelled += 1 }
        }
    }

    private let clock = Clock(), tiles = Tiles(), location = Location()
    private let dubai = PlatformCoordinate(latitude: 25.2, longitude: 55.27)!
    private var events: [String] = []

    private func map(_ surface: Surface) -> DesktopMapView {
        let map = DesktopMapView(surface, location: location, timing: clock.timing) { [tiles] style, _ in style == .satellite ? nil : tiles }
        map.onEvent = { [unowned self, weak map] event in
            switch event {
            case .regionWillChange: self.events.append(map?.movesUnderPointer == true ? "will by hand" : "will")
            case .regionDidChange: self.events.append("did")
            case .locationDenied: self.events.append("denied")
            case let .userLocation(fix): self.events.append("user \(fix.latitude)")
            }
        }
        return map
    }

    private func assertNear(_ found: PlatformCoordinate?, _ wanted: PlatformCoordinate, _ accuracy: Double = 1e-6, line: UInt = #line) {
        XCTAssertEqual(found?.latitude ?? .nan, wanted.latitude, accuracy: accuracy, line: line)
        XCTAssertEqual(found?.longitude ?? .nan, wanted.longitude, accuracy: accuracy, line: line)
    }

    func testPointsAndCoordinatesAgree() throws {
        let size = CGSize(width: 640, height: 480)
        for (latitude, longitude, span) in [(25.2, 55.27, 0.01), (-54.8, -179.99, 1), (0, 0, 40), (70, 179.9, 5)] {
            let center = try XCTUnwrap(PlatformCoordinate(latitude: latitude, longitude: longitude)), camera = DesktopMapCamera(center, span: span, in: size)
            assertNear(camera.center, center)
            for point in [CGPoint(x: 0, y: 0), CGPoint(x: 320, y: 240), CGPoint(x: 639, y: 13)] {
                let back = camera.point(of: try XCTUnwrap(camera.coordinate(at: point, in: size)), in: size)
                XCTAssertEqual(back.x, point.x, accuracy: 1e-3)
                XCTAssertEqual(back.y, point.y, accuracy: 1e-3)
            }
            let west = try XCTUnwrap(camera.coordinate(at: CGPoint(x: 0, y: 240), in: size)), north = try XCTUnwrap(camera.coordinate(at: CGPoint(x: 320, y: 0), in: size))
            XCTAssertGreaterThanOrEqual(abs((center.longitude - west.longitude).remainder(dividingBy: 360)) + 1e-9, span / 2)
            XCTAssertGreaterThanOrEqual(north.latitude - latitude + 1e-9, span / 2)
        }
    }

    func testTheCameraStaysInsideTheWorld() {
        let size = CGSize(width: 800, height: 600), start = DesktopMapCamera(dubai, span: 100, in: size)
        let far = start.moved(by: CGPoint(x: 1e7, y: 1e7), in: size)
        XCTAssertTrue((0 ..< 1).contains(far.x))
        XCTAssertGreaterThanOrEqual(far.y * far.side + 1e-6, 300)
        XCTAssertGreaterThanOrEqual(start.zoomed(by: -50, around: .zero, in: size).side + 1e-6, 800)
        XCTAssertEqual(start.zoomed(by: 50, around: .zero, in: size).zoom, 19)
        XCTAssertEqual(start.zoomed(by: .nan, around: .zero, in: size).zoom, log2(800.0 / 256), accuracy: 1e-9)
    }

    func testTilesCoverTheViewAcrossTheDateLine() throws {
        let size = CGSize(width: 700, height: 500), camera = DesktopMapCamera(try XCTUnwrap(PlatformCoordinate(latitude: 10, longitude: 180)), span: 10, in: size)
        let found = camera.tiles(in: size), count = 1 << (found.first?.tile.zoom ?? 0)
        XCTAssertTrue(found.contains { $0.tile.x == 0 })
        XCTAssertTrue(found.contains { $0.tile.x == count - 1 })
        XCTAssertTrue(found[0].frame.contains(CGPoint(x: 350, y: 250)) || found[0].frame.maxX == 350 || found[0].frame.minX == 350)
        for x in stride(from: CGFloat(0.5), to: 700, by: 33) {
            for y in stride(from: CGFloat(0.5), to: 500, by: 33) { XCTAssertEqual(found.filter { $0.frame.contains(CGPoint(x: x, y: y)) }.count, 1) }
        }
        XCTAssertTrue(camera.tiles(in: .zero).isEmpty)
    }

    func testDraggingMovesThePlaceWithThePointer() throws {
        let surface = Surface(CGSize(width: 600, height: 400)), map = map(surface)
        map.focus(dubai, span: 0.05, animated: false)
        XCTAssertEqual(events, ["will", "did"])
        events = []
        let held = try XCTUnwrap(map.coordinate(at: CGPoint(x: 200, y: 150)))
        surface.send(.mouseDown, 200, 150)
        surface.send(.mouseDragged, 201, 151)
        XCTAssertEqual(events, [])
        for step in 1 ... 5 { surface.send(.mouseDragged, 200 + CGFloat(step) * 20, 150 - CGFloat(step) * 10) }
        XCTAssertEqual(events, ["will by hand"])
        assertNear(map.coordinate(at: CGPoint(x: 300, y: 100)), held, 1e-3)
        surface.send(.mouseUp, 300, 100)
        XCTAssertEqual(events, ["will by hand", "did"])
        XCTAssertFalse(map.movesUnderPointer)
    }

    func testTheWheelZoomsAroundThePointerAndSettles() throws {
        let surface = Surface(CGSize(width: 600, height: 400)), map = map(surface), place = CGPoint(x: 90, y: 310)
        map.focus(dubai, span: 0.05, animated: false)
        events = []
        let under = try XCTUnwrap(map.coordinate(at: place)), corner = try XCTUnwrap(map.coordinate(at: .zero))
        for _ in 0 ..< 4 {
            surface.send(.scroll, place.x, place.y, scroll: CGPoint(x: 0, y: 1))
            clock.run(0.1)
        }
        assertNear(map.coordinate(at: place), under)
        XCTAssertLessThan(try XCTUnwrap(map.coordinate(at: .zero)).latitude, corner.latitude)
        XCTAssertEqual(events, ["will by hand"])
        clock.run(0.2)
        XCTAssertEqual(events, ["will by hand", "did"])
        let center = try XCTUnwrap(map.coordinate(at: CGPoint(x: 300, y: 200)))
        surface.send(.scroll, 300, 200, scroll: CGPoint(x: 30, y: -40), precise: true)
        assertNear(map.coordinate(at: CGPoint(x: 330, y: 160)), center)
        surface.send(.scroll, 300, 200, scroll: CGPoint(x: 0, y: 100), precise: true, modifiers: .control)
        XCTAssertNotEqual(map.coordinate(at: CGPoint(x: 330, y: 160)), center)
        let left = try XCTUnwrap(map.coordinate(at: place)).longitude, wide = try XCTUnwrap(map.coordinate(at: CGPoint(x: 190, y: 310))).longitude - left
        for lines in [3.0, 9] { surface.send(.scroll, place.x, place.y, scroll: CGPoint(x: 0, y: lines)) }
        XCTAssertEqual(try XCTUnwrap(map.coordinate(at: CGPoint(x: 190, y: 310))).longitude - left, wide / 4, accuracy: 1e-9)
    }

    func testAScreenWithAnotherScaleGetsTheMapAgain() {
        let surface = Surface(CGSize(width: 300, height: 200)), map = map(surface)
        map.focus(dubai, span: 0.05, animated: false)
        var scales: [CGFloat] = []
        map.setPin(PlatformMapPin(.avatar { scale, _ in scales.append(scale); return PlatformBlockObservation {} }), at: dubai)
        for scale in [1.25, 1.25] {
            let before = surface.shows
            surface.scale = scale
            XCTAssertEqual(surface.shows, before + 1)
        }
        XCTAssertEqual(scales, [2, 1.25])
    }

    func testAPinchZoomsAroundThePointerAndSettles() throws {
        let surface = Surface(CGSize(width: 400, height: 300)), map = map(surface), point = CGPoint(x: 90, y: 210)
        map.focus(dubai, span: 0.05, animated: false)
        events = []
        let place = try XCTUnwrap(map.coordinate(at: point)), beside = CGPoint(x: 190, y: 210)
        let before = try XCTUnwrap(map.coordinate(at: beside)).longitude - place.longitude
        for _ in 0 ..< 2 { surface.onMagnify?(0.25, point) }
        assertNear(map.coordinate(at: point), place)
        XCTAssertEqual(try XCTUnwrap(map.coordinate(at: beside)).longitude - place.longitude, before / (1.25 * 1.25), accuracy: 1e-9)
        for change in [0, -1, -2, CGFloat.nan] { surface.onMagnify?(change, point) }
        XCTAssertEqual(events, ["will by hand"])
        clock.run(1)
        XCTAssertEqual(events, ["will by hand", "did"])
        surface.send(.mouseDown, 10, 10)
        let still = map.coordinate(at: beside)
        surface.onMagnify?(0.5, point)
        XCTAssertEqual(map.coordinate(at: beside), still)
    }

    func testAnAnimatedFocusArrivesAndAPressStopsIt() throws {
        let surface = Surface(CGSize(width: 600, height: 400)), map = map(surface), near = try XCTUnwrap(PlatformCoordinate(latitude: 25.21, longitude: 55.28))
        map.focus(dubai, span: 0.05, animated: false)
        events = []
        map.focus(near, span: 0.02, animated: true)
        XCTAssertEqual(events, ["will"])
        clock.run(0.15)
        let halfway = try XCTUnwrap(map.coordinate(at: CGPoint(x: 300, y: 200)))
        XCTAssertTrue((25.2 ... 25.21).contains(halfway.latitude) && halfway != near && halfway != dubai)
        clock.run(0.3)
        XCTAssertEqual(events, ["will", "did"])
        assertNear(map.coordinate(at: CGPoint(x: 300, y: 200)), near)
        events = []
        map.zoom(by: 0.5)
        clock.run(0.1)
        surface.send(.mouseDown, 10, 10)
        XCTAssertEqual(events, ["will", "did"])
        let stopped = map.coordinate(at: .zero)
        clock.run(1)
        XCTAssertEqual(map.coordinate(at: .zero), stopped)
    }

    func testTwoQuickZoomsAddUp() throws {
        let surface = Surface(CGSize(width: 600, height: 400)), map = map(surface)
        map.focus(dubai, span: 0.08, animated: false)
        func width() throws -> Double { try XCTUnwrap(map.coordinate(at: CGPoint(x: 600, y: 200))).longitude - XCTUnwrap(map.coordinate(at: CGPoint(x: 0, y: 200))).longitude }
        let before = try width()
        map.zoom(by: 0.5)
        clock.run(0.1)
        map.zoom(by: 0.5)
        clock.run(1)
        XCTAssertEqual(try width(), before / 4, accuracy: 1e-9)
        surface.send(.mouseDown, 300, 200, clicks: 2)
        XCTAssertEqual(events.last, "will by hand")
        surface.send(.mouseUp, 300, 200, clicks: 2)
        clock.run(1)
        XCTAssertEqual(try width(), before / 8, accuracy: 1e-9)
    }

    func testAPressOnThePinIsNotADrag() throws {
        let surface = Surface(CGSize(width: 600, height: 400), isFlipped: false), map = map(surface)
        var presses = 0
        map.focus(dubai, span: 0.05, animated: false)
        map.setPin(PlatformMapPin(.icon(.empty), accessibilityLabel: "Place") { presses += 1 }, at: dubai)
        XCTAssertEqual(surface.scene?.pinLabel, "Place")
        XCTAssertEqual(try XCTUnwrap(surface.scene?.pin?.frame.maxY), 200, accuracy: 1e-6)
        surface.send(.mouseDown, 300, 220)
        surface.send(.mouseUp, 300, 220)
        XCTAssertEqual(presses, 1)
        surface.send(.mouseDown, 300, 180)
        surface.send(.mouseUp, 300, 180)
        XCTAssertEqual(presses, 1)
        surface.send(.mouseDown, 300, 220)
        surface.send(.mouseDragged, 300, 250)
        surface.send(.mouseUp, 300, 250)
        XCTAssertEqual(presses, 1)
        surface.onPressPin?()
        XCTAssertEqual(presses, 2)
        let corner = map.coordinate(at: .zero)
        surface.send(.mouseDown, 300, 250, clicks: 2)
        surface.send(.mouseUp, 300, 250, clicks: 2)
        clock.run(1)
        XCTAssertEqual(presses, 3)
        XCTAssertEqual(map.coordinate(at: .zero), corner)
        XCTAssertGreaterThan(try XCTUnwrap(map.coordinate(at: CGPoint(x: 0, y: 400))).latitude, try XCTUnwrap(map.coordinate(at: .zero)).latitude)
    }

    func testThePictureOfAPersonArrivesLater() throws {
        let surface = Surface(CGSize(width: 600, height: 400)), map = map(surface)
        var show: ((PlatformImage?) -> Void)?, cancelled = false
        map.focus(dubai, span: 0.05, animated: false)
        map.setPin(PlatformMapPin(.avatar { scale, ready in
            XCTAssertEqual(scale, 2)
            show = ready
            return PlatformBlockObservation { cancelled = true }
        }), at: dubai)
        guard case .avatar(nil, _)? = surface.scene?.pin else { return XCTFail("an empty circle comes first") }
        show?(.empty)
        guard case .avatar(.some, _)? = surface.scene?.pin else { return XCTFail("the picture is shown") }
        map.setPin(PlatformMapPin(.avatar(nil)), at: dubai)
        XCTAssertTrue(cancelled)
        guard case .avatar(nil, _)? = surface.scene?.pin else { return XCTFail("the picture goes away") }
    }

    func testAnotherPersonNeverKeepsTheOldPicture() throws {
        let surface = Surface(CGSize(width: 600, height: 400)), map = map(surface), near = try XCTUnwrap(PlatformCoordinate(latitude: 25.21, longitude: 55.28))
        var shows: [(PlatformImage?) -> Void] = []
        let pin = PlatformMapPin(.avatar { _, show in
            shows.append(show)
            return PlatformBlockObservation {}
        })
        func hasPicture() -> Bool { if case .avatar(.some, _)? = surface.scene?.pin { return true } else { return false } }
        map.focus(dubai, span: 0.05, animated: false)
        map.setPin(pin, at: dubai)
        shows[0](.empty)
        map.setPin(pin, at: near)
        XCTAssertTrue(hasPicture())
        map.setPin(pin, at: near)
        XCTAssertFalse(hasPicture())
        shows[1](.empty)
        XCTAssertFalse(hasPicture())
        shows[2](.empty)
        XCTAssertTrue(hasPicture())
    }

    func testMovingTheMapEndsTheWaitForTheUser() throws {
        let surface = Surface(CGSize(width: 600, height: 400)), map = map(surface)
        map.focus(dubai, span: 0.05, animated: false)
        map.showsUserLocation = true
        map.focus(nil, span: 0.05, animated: false)
        surface.send(.mouseDown, 100, 100)
        surface.send(.mouseDragged, 200, 100)
        events = []
        surface.send(.mouseMoved, 210, 100)
        XCTAssertEqual(events, ["did"])
        XCTAssertFalse(map.movesUnderPointer)
        location.requests[0](.success(try XCTUnwrap(PlatformLocationFix(latitude: 1, longitude: 2, accuracy: 100, date: Date()))))
        XCTAssertEqual(events, ["did", "user 1.0"])
    }

    func testTheUsersPlaceIsShownAndFollowedOnRequest() throws {
        let surface = Surface(CGSize(width: 600, height: 400)), map = map(surface)
        map.focus(nil, span: 0.05, animated: false)
        XCTAssertEqual(events, [])
        map.showsUserLocation = true
        map.focus(nil, span: 0.05, animated: false)
        location.requests[0](.success(try XCTUnwrap(PlatformLocationFix(latitude: 25.2, longitude: 55.27, accuracy: 100, date: Date()))))
        XCTAssertEqual(events, ["user 25.2", "will", "did"])
        assertNear(map.coordinate(at: CGPoint(x: 300, y: 200)), dubai)
        XCTAssertEqual(try XCTUnwrap(surface.scene?.user).x, 300, accuracy: 1e-6)
        XCTAssertGreaterThan(try XCTUnwrap(surface.scene).userRadius, 1)
        clock.run(15)
        XCTAssertEqual(location.requests.count, 2)
        location.requests[1](.failure(.unavailable))
        clock.run(15)
        XCTAssertEqual(location.requests.count, 3)
        location.requests[2](.failure(.denied))
        XCTAssertEqual(events.last, "denied")
        clock.run(60)
        XCTAssertEqual(location.requests.count, 3)
        map.showsUserLocation = false
        XCTAssertNil(surface.scene?.user)
    }

    func testAnAnswerThatTellsNothingNewLeavesTheMapAlone() throws {
        let map = map(Surface(CGSize(width: 600, height: 400)))
        map.showsUserLocation = true
        for (latitude, accuracy, isNews) in [(25.2, 100.0, true), (25.2, 100, false), (25.2005, 90, false), (25.202, 100, true), (25.202, 40, true)] {
            events = []
            location.requests.last?(.success(try XCTUnwrap(PlatformLocationFix(latitude: latitude, longitude: 55.27, accuracy: accuracy, date: Date()))))
            XCTAssertEqual(events, isNews ? ["user \(latitude)"] : [], "\(latitude) \(accuracy)")
            clock.run(15)
        }
        XCTAssertEqual(location.requests.count, 6)
    }

    func testTilesLoadAFewAtATimeAndStopWhenTheyLeave() throws {
        tiles.answers = false
        let surface = Surface(CGSize(width: 900, height: 700)), map = map(surface)
        map.focus(dubai, span: 0.05, animated: false)
        let asked = Array(tiles.waiting.keys)
        XCTAssertEqual(asked.count, 6)
        XCTAssertEqual(surface.scene?.pieces.count, 0)
        tiles.reply(asked[0], Tiles.picture)
        XCTAssertEqual(tiles.waiting.count, 6)
        XCTAssertEqual(surface.scene?.pieces.count, 1)
        let before = Set(tiles.waiting.keys)
        map.focus(try XCTUnwrap(PlatformCoordinate(latitude: -30, longitude: 10)), span: 0.05, animated: false)
        XCTAssertTrue(before.isSubset(of: tiles.cancelled))
        XCTAssertEqual(tiles.waiting.count, 6)
        XCTAssertTrue(before.isDisjoint(with: tiles.waiting.keys))
    }

    func testAFlightAsksOnlyForTheTilesOfItsEnd() throws {
        let surface = Surface(CGSize(width: 360, height: 300)), map = map(surface)
        map.focus(dubai, span: 90, animated: false)
        (tiles.answers, tiles.asked) = (false, [])
        map.focus(dubai, span: 0.005, animated: true)
        clock.run(0.15)
        XCTAssertFalse(tiles.asked.isEmpty)
        clock.run(1)
        XCTAssertEqual(tiles.cancelled, [])
        XCTAssertEqual(Set(tiles.asked), Set(DesktopMapCamera(dubai, span: 0.005, in: surface.content.bounds.size).tiles(in: surface.content.bounds.size).map(\.tile)))
        (tiles.answers, tiles.asked) = (true, [])
        map.focus(dubai, span: 90, animated: true)
        clock.run(0.15)
        tiles.asked = []
        surface.send(.mouseDown, 10, 10)
        XCTAssertFalse(tiles.asked.isEmpty)
    }

    func testAFailedTileIsAskedAgainLater() throws {
        tiles.answers = false
        let surface = Surface(CGSize(width: 200, height: 200)), map = map(surface)
        map.focus(dubai, span: 0.05, animated: false)
        let tile = try XCTUnwrap(tiles.waiting.keys.first)
        func count() -> Int { tiles.asked.filter { $0 == tile }.count }
        tiles.reply(tile, nil)
        XCTAssertEqual(count(), 1)
        clock.run(1.9)
        XCTAssertEqual(count(), 1)
        clock.run(0.2)
        XCTAssertEqual(count(), 2)
        tiles.reply(tile, [1, 2, 3])
        clock.run(3.9)
        XCTAssertEqual(count(), 2)
        clock.run(0.2)
        XCTAssertEqual(count(), 3)
        tiles.reply(tile, Tiles.picture)
        clock.run(100)
        XCTAssertEqual(count(), 3)
    }

    func testAFailedTileSetsNoTimerWhileEveryPlaceIsTaken() {
        var now = 100.0, delays: [Double] = [], action: (() -> Void)?
        let timing = DesktopMapTiming(now: { now }, after: { seconds, next in
            delays.append(seconds)
            action = next
            return PlatformBlockObservation { action = nil }
        }, deliver: { $0() })
        let loader = DesktopMapTiles(tiles, timing: timing), wanted = (0 ..< 12).map { DesktopMapTile(zoom: 4, x: $0, y: 0) }
        tiles.answers = false
        loader.request(wanted)
        tiles.reply(wanted[0], nil)
        XCTAssertEqual(tiles.asked, Array(wanted[0 ... 6]))
        now += 3
        action?()
        loader.request(wanted)
        XCTAssertEqual(delays, [])
        XCTAssertEqual(tiles.asked.count, 7)
        tiles.reply(wanted[1], Tiles.picture)
        XCTAssertEqual(tiles.asked.last, wanted[0])
        while let tile = tiles.waiting.keys.first(where: { $0 != wanted[0] }) { tiles.reply(tile, Tiles.picture) }
        XCTAssertEqual(delays, [])
        tiles.reply(wanted[0], nil)
        XCTAssertEqual(delays, [4])
        now += 4
        action?()
        tiles.reply(wanted[0], Tiles.picture)
        XCTAssertTrue(wanted.allSatisfy { loader.image($0) != nil })
        XCTAssertEqual(delays, [4])
    }

    func testCoarserAndFinerTilesStandInForMissingOnes() throws {
        for factor in [0.25, 2] {
            tiles.answers = true
            let surface = Surface(CGSize(width: 512, height: 512)), map = map(surface)
            map.focus(dubai, span: 0.05, animated: false)
            tiles.answers = false
            map.zoom(by: factor)
            clock.run(1)
            XCTAssertFalse(tiles.waiting.isEmpty)
            let pieces = try XCTUnwrap(surface.scene?.pieces)
            XCTAssertTrue(pieces.contains { $0.frame.covers(CGPoint(x: 256.5, y: 256.5)) }, "\(factor)")
        }
    }

    func testTheCacheKeepsTheLastTilesOnly() {
        var changes = 0
        let loader = DesktopMapTiles(tiles, timing: clock.timing, limit: 4, atOnce: 2)
        loader.onChange = { changes += 1 }
        let all = (0 ..< 6).map { DesktopMapTile(zoom: 5, x: $0, y: 0) }
        for tile in all { loader.request([tile, tile]) }
        XCTAssertEqual(changes, 6)
        XCTAssertEqual(all.map { loader.image($0) != nil }, [false, false, true, true, true, true])
        loader.request(all)
        XCTAssertTrue(all.allSatisfy { loader.image($0) != nil })
    }

    func testStylesWithoutTilesFallBackAndAppearanceReachesTheSurface() {
        let surface = Surface(CGSize(width: 300, height: 300)), map = map(surface)
        map.focus(dubai, span: 0.05, animated: false)
        let first = tiles.asked.count
        map.style = .satellite
        XCTAssertGreaterThan(tiles.asked.count, first)
        XCTAssertFalse(surface.scene?.pieces.isEmpty ?? true)
        map.setAppearance(isDark: true)
        map.setAccessibilityLabel("Map")
        map.roundCorners(12)
        XCTAssertEqual(surface.isDark, true)
        XCTAssertEqual(surface.label, "Map")
        XCTAssertEqual(surface.radius, 12)
    }

    func testThePlatformMakesAMapOnTheSurfaceOfItsWindows() throws {
        let platform = Platform.headless(), surface = Surface(CGSize(width: 200, height: 100)), asked = tiles
        XCTAssertNil(platform.makeMapView(accessibilityLabel: "Map"))
        let previous = (Platform.mapSurface, Platform.mapTiles, Platform.current), whole = Platform.headless()
        defer {
            (Platform.mapSurface, Platform.mapTiles) = (previous.0, previous.1)
            Platform.install(previous.2)
        }
        (Platform.mapSurface, Platform.mapTiles) = ({ surface }, { _, _ in asked })
        Platform.install(whole)
        try XCTUnwrap(whole.location as? HeadlessLocation).result = .success(try XCTUnwrap(PlatformLocationFix(latitude: 25.2, longitude: 55.27, accuracy: 10, date: Date())))
        let picker = try XCTUnwrap(platform.makeMapView(accessibilityLabel: "Map"))
        XCTAssertEqual(surface.label, "Map")
        XCTAssertFalse(picker.showsUserLocation)
        XCTAssertFalse(asked.asked.isEmpty)
        let preview = try XCTUnwrap(platform.makePreviewMap(showsPitchControl: true, showsBuildings: true))
        XCTAssertTrue(preview.showsUserLocation)
        XCTAssertTrue(preview.host === surface.content)
        let found = expectation(description: "position")
        preview.onEvent = { if case .userLocation = $0 { found.fulfill() } }
        wait(for: [found], timeout: 5)
    }

    func testAResizedMapKeepsItsCenterAndAReleasedOneStops() {
        tiles.answers = false
        let surface = Surface(CGSize(width: 300, height: 300))
        var map: DesktopMapView? = map(surface)
        map?.focus(dubai, span: 0.05, animated: false)
        surface.content.frame.size = CGSize(width: 500, height: 260)
        assertNear(map?.coordinate(at: CGPoint(x: 250, y: 130)), dubai)
        map?.showsUserLocation = true
        weak var released = map
        map = nil
        XCTAssertNil(released)
        XCTAssertTrue(tiles.waiting.isEmpty)
        XCTAssertEqual(location.cancelled, 1)
    }
}
