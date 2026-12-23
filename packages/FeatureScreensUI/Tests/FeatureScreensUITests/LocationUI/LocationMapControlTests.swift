import AppKit
import InputDataUI
import LoomAppKit
import LoomCompiler
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import FeatureScreensUI

final class LocationMapControlTests: XCTestCase {
    private final class MapSurface: NSView {
        override func mouseDown(with _: NSEvent) {}
        override func mouseDragged(with _: NSEvent) {}
        override func mouseUp(with _: NSEvent) {}
    }

    private final class FakeMap: PlatformMapView {
        let surface = MapSurface()
        var host: PlatformHost { surface }
        var style = PlatformMapStyle.standard, showsUserLocation = false, zooms: [Double] = []
        var focuses: [(coordinate: PlatformCoordinate?, span: Double, animated: Bool)] = [], points: [CGPoint] = []
        var onEvent: ((PlatformMapEvent) -> Void)?
        func focus(_ coordinate: PlatformCoordinate?, span: Double, animated: Bool) { focuses.append((coordinate, span, animated)) }
        func zoom(by factor: Double) { zooms.append(factor) }
        func coordinate(at point: CGPoint) -> PlatformCoordinate? {
            points.append(point)
            return PlatformCoordinate(latitude: 10, longitude: 20)
        }
    }

    private let map = FakeMap(), onMap = CGPoint(x: 40, y: 150), onPin = CGPoint(x: 180, y: 90), onButton = CGPoint(x: 330, y: 170), onRow = CGPoint(x: 180, y: 280)
    private var previous: PlatformServicing!, window: Window?, screen: LoomScreenController?, control: LocationMapControl?, records: [Value] = []

    override func setUp() {
        super.setUp()
        previous = Platform.current
        Platform.install(Platform.headless(windows: HeadlessWindows()))
    }

    override func tearDown() {
        window?.close()
        (window, screen, control) = (nil, nil, nil)
        Platform.install(previous)
        super.tearDown()
    }

    private func open(mode: String = "normal", layer: String = "map") throws {
        let size = NSSize(width: 360, height: 300)
        let document = try LoomCompiler.compile("""
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Media("locationPicker:\(mode):300:\(layer):0:100:0.3").frame(height: 200).fillWidth().id("map")
                Rect().frame(width: 36, height: 36).background("#ffffff").margin(leading: 312, top: 152).aboveNatives().onTap { emit("zoom") }.id("button")
                HStack(spacing: 0) { Rect().frame(width: 40, height: 70).background("#ff0000") }.justify(.center).frame(height: 130).fillWidth().hitThrough().aboveNatives().id("pin")
            }.frame(height: 200).fillWidth()
            Rect().frame(height: 100).fillWidth().background("#eeeeee").onTap { emit("send") }.id("row")
        }.frame(width: 360, height: 300)
        """)
        let made = LoomScreens.make(.binary(document.encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, account: nil, media: { [unowned self] _, _ in
            control = LocationMapControl(map) { [unowned self] in records.append($0) }
            return control
        })
        let screen = try XCTUnwrap(made as? LoomScreenController)
        screen.barHeight = 0
        screen.loadViewIfNeeded(NSRect(origin: .zero, size: size))
        XCTAssertNotNil(control)
        XCTAssertNil(map.surface.window)
        let window = Window(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = screen.view
        (self.screen, self.window) = (screen, window)
        XCTAssertTrue(map.surface.window === window)
        XCTAssertEqual(map.surface.frame.size, NSSize(width: 360, height: 200))
        settle()
    }

    private func settle() {
        let delivered = expectation(description: "delivered")
        DispatchQueue.main.async { DispatchQueue.main.async { DispatchQueue.main.async { delivered.fulfill() } } }
        wait(for: [delivered], timeout: 5)
    }

    private func send(_ type: NSEvent.EventType, at point: CGPoint) throws {
        let window = try XCTUnwrap(window), event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: 300 - point.y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        window.sendEvent(event)
    }

    private func press(_ start: CGPoint, dragTo end: CGPoint) throws -> [String] {
        records = []
        try send(.leftMouseDown, at: start)
        try send(.leftMouseDragged, at: CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2))
        try send(.leftMouseDragged, at: end)
        try send(.leftMouseUp, at: end)
        settle()
        return names
    }

    private var names: [String] { records.compactMap { if case let .record(fields) = $0 { return fields["event"]?.text } else { return nil } } }

    func testDraggingTheMapReportsOneDragPerPress() throws {
        try open()
        XCTAssertEqual(try press(onMap, dragTo: CGPoint(x: 90, y: 120)), ["drag"])
        XCTAssertEqual(try press(onMap, dragTo: CGPoint(x: 90, y: 280)), ["drag"])
    }

    func testADragCountsOnlyWhenThePressStartsOnTheMap() throws {
        try open()
        XCTAssertEqual(try press(onRow, dragTo: CGPoint(x: 183, y: 281)), [])
        XCTAssertEqual(try press(onRow, dragTo: onMap), [])
        XCTAssertEqual(try press(onButton, dragTo: onMap), [])
        XCTAssertEqual(try press(onPin, dragTo: CGPoint(x: 120, y: 60)), ["drag"])
        XCTAssertEqual(try press(onMap, dragTo: onRow), ["drag"])
        try send(.leftMouseDown, at: onMap)
        try send(.leftMouseUp, at: onMap)
        XCTAssertEqual(try press(onRow, dragTo: onMap), [])
    }

    func testAPressOnAnExpandedMapCollapsesTheList() throws {
        try open(mode: "expanded")
        records = []
        try send(.leftMouseDown, at: onRow)
        try send(.leftMouseUp, at: onRow)
        settle()
        XCTAssertEqual(records, [])
        try send(.leftMouseDown, at: onMap)
        settle()
        XCTAssertEqual(records, [.record(["event": "collapse", "latitude": .double(10), "longitude": .double(20)])])
    }

    func testAFocusWaitsForLayoutAndTheLastOneWins() throws {
        let control = try XCTUnwrap(LocationMapControl(map) { _ in }), coordinate = PlatformCoordinate(latitude: 1, longitude: 2)
        control.focus((nil, 0.5, false))
        control.focus((coordinate, 0.005, true))
        XCTAssertTrue(map.focuses.isEmpty)
        map.surface.frame = NSRect(x: 0, y: 0, width: 360, height: 0)
        XCTAssertTrue(map.focuses.isEmpty)
        map.surface.frame = NSRect(x: 0, y: 0, width: 360, height: 200)
        map.surface.frame = NSRect(x: 0, y: 0, width: 360, height: 220)
        XCTAssertEqual(map.focuses.map(\.coordinate), [coordinate])
        XCTAssertEqual(map.focuses.map(\.span), [0.005])
        XCTAssertEqual(map.focuses.map(\.animated), [true])
        control.focus((nil, 0.005, false))
        XCTAssertEqual(map.focuses.count, 2)
    }

    func testAFocusGivenBeforeTheMapExistsIsAppliedOnce() throws {
        let coordinate = PlatformCoordinate(latitude: 1, longitude: 2)
        let control = try XCTUnwrap(LocationMapControl(map, focus: (coordinate, 0.005, false)) { _ in })
        XCTAssertTrue(map.focuses.isEmpty)
        map.surface.frame = NSRect(x: 0, y: 0, width: 360, height: 200)
        map.surface.frame = NSRect(x: 0, y: 0, width: 360, height: 220)
        withExtendedLifetime(control) {}
        XCTAssertEqual(map.focuses.map(\.coordinate), [coordinate])
        XCTAssertEqual(map.focuses.map(\.span), [0.005])
        XCTAssertEqual(map.focuses.map(\.animated), [false])
    }

    func testMapEventsAndDeniedAccessCarryThePinCoordinate() throws {
        try open(layer: "satellite")
        XCTAssertEqual(map.style, .satellite)
        XCTAssertFalse(map.showsUserLocation)
        let pin: [String: Value] = ["latitude": .double(10), "longitude": .double(20)]
        XCTAssertEqual(records.last, .record(pin.merging(["event": "denied", "request": .bool(true)]) { $1 }))
        XCTAssertEqual(map.points.last?.x, 180)
        XCTAssertEqual(map.points.last?.y, 100)
        records = []
        map.onEvent?(.userLocation(try XCTUnwrap(PlatformLocationFix(latitude: 1, longitude: 2, accuracy: 3, date: Date()))))
        map.onEvent?(.regionWillChange)
        map.onEvent?(.regionDidChange)
        map.onEvent?(.locationDenied)
        XCTAssertEqual(records, [])
        settle()
        XCTAssertEqual(records, [
            .record(["event": "user", "latitude": .double(1), "longitude": .double(2), "accuracy": .double(3)]),
            .record(["event": "will"]),
            .record(pin.merging(["event": "did"]) { $1 }),
            .record(pin.merging(["event": "denied", "request": .bool(false)]) { $1 })
        ])
    }

    func testAFoundLocationShowsTheUserAndClosingReleasesTheControl() throws {
        let headless = try XCTUnwrap(Platform.current.location as? HeadlessLocation)
        headless.result = .success(try XCTUnwrap(PlatformLocationFix(latitude: 1, longitude: 2, accuracy: 3, date: Date())))
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 360, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(map.surface)
        self.window = window
        weak var released: LocationMapControl?
        autoreleasepool {
            control = LocationMapControl(map) { [unowned self] in records.append($0) }
            map.surface.frame = NSRect(x: 0, y: 100, width: 360, height: 200)
            released = control
            settle()
        }
        XCTAssertTrue(map.showsUserLocation)
        XCTAssertEqual(try press(onMap, dragTo: onPin), ["drag"])
        autoreleasepool { control = nil }
        XCTAssertNil(released)
        XCTAssertEqual(try press(onMap, dragTo: onPin), [])
    }
}
