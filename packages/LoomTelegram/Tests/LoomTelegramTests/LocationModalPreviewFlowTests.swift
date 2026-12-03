import XCTest
import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-171):
// - An address is geocoded into a venue titled with the address; no coordinates means no modal (host)
// - 380x400 modal titled LocationPreview.Title with a close button
// - Map centred on the venue pin at the overview span, with zoom controls, buildings and the user's location (native map)
// - The user's location updates the details line to "<distance> away"; before a fix it shows "latitude, longitude"
// - Details row: venue title or LocationPreview.Location, then "<address> • " when the venue has an address; it is a button for VoiceOver with the title and address
// - Tapping the details row zooms to the venue
// - Tapping the pin returns to the overview of the venue
// - The locate button (locationMapLocated, VoiceOver.Common.Location) zooms to the user's location
// - Open in Maps closes the modal and opens https://maps.google.com/maps?q=<lat>,<lon> with six decimals

final class LocationModalPreviewFlowTests: XCTestCase {
    private final class Calls {
        var distances: [[Value]] = []
        var actions: [String] = []
    }

    private func screen(_ calls: Calls, title: Value = .null, address: Value = .null) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("LocationUI/Sources/LocationUI/Loom/location.preview.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("locationPreview.distance") { args in
            calls.distances.append(args)
            return .string("800 metres")
        }
        libraries.implementAction("ui.done") { _, _ in calls.actions.append("done") }
        libraries.implementAction("navigate.link") { args, _ in calls.actions.append(args[0].text) }

        let source = try String(contentsOf: path, encoding: .utf8)
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "LocationPreview.Title")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["rightButton"], .string("locateButton"))
        XCTAssertEqual(doc.meta["button"], .string("LocationPreview.OpenInMaps"))
        XCTAssertNil(doc.meta["returnKey"])
        XCTAssertEqual(doc.meta["width"]?.asInt, 380)
        XCTAssertEqual(doc.meta["height"]?.asInt, 400)

        let environment = DefaultEnvironment(strings: [
            "LocationPreview.Location": "Location",
            "LocationPreview.DistanceAway": "%@ away",
            "bullet": "•",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, initialState: [
            "venue": .record([
                "latitude": .double(37.7955),
                "longitude": .double(-122.3937),
                "coordinateText": .string("37.7955, -122.3937"),
                "title": title,
                "address": address,
            ]),
        ], libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(runtime.root), id)
    }

    private func texts(_ element: Element) -> [String] {
        if element.kind == .text { return [element.style.text] }
        return element.children.flatMap(texts)
    }

    private func changeMap(_ runtime: LoomRuntime, to value: Value) throws {
        let map = try element("map", in: runtime)
        runtime.perform(action: try XCTUnwrap(map.style.onChange), on: map, arguments: [value])
    }

    func testCoordinateFallbackAndLocateWithoutFix() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(try texts(element("map_data", in: runtime)), ["Location", "37.7955, -122.3937"])
        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertEqual(try element("map", in: runtime).style.image, "venue-preview:overview:0")
        XCTAssertEqual(runtime.value(of: "userLocation"), .null)
        XCTAssertTrue(calls.distances.isEmpty)
        XCTAssertTrue(calls.actions.isEmpty)
    }

    func testLocatedVenueFormatsDistanceAndRecentersOnDetailsAndPin() throws {
        let calls = Calls()
        let runtime = try screen(calls, title: .string("Ferry Building"), address: .string("1 Ferry Building"))
        XCTAssertEqual(try texts(element("map_data", in: runtime)), ["Ferry Building", "1 Ferry Building • 37.7955, -122.3937"])
        let details = try element("map_data", in: runtime)
        XCTAssertEqual(details.style.accessibilityLabel, "Ferry Building")
        XCTAssertEqual(details.style.accessibilityRole, "button")
        XCTAssertEqual(details.style.accessibilityValue, .string("1 Ferry Building"))
        XCTAssertEqual(runtime.value(of: "locateButton"), .record(["image": .string("icon.locationMapLocated"), "label": .string("VoiceOver.Common.Location")]))

        let location = Value.record(["latitude": .double(37.7898), "longitude": .double(-122.4009)])
        try changeMap(runtime, to: location)
        XCTAssertEqual(try texts(element("map_data", in: runtime)), ["Ferry Building", "1 Ferry Building • 800 metres away"])
        XCTAssertEqual(calls.distances.last, [try XCTUnwrap(runtime.value(of: "venue")), location])

        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertEqual(try element("map", in: runtime).style.image, "venue-preview:user:1")
        let row = try element("map_data", in: runtime)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(try element("map", in: runtime).style.image, "venue-preview:venue:2")
        try changeMap(runtime, to: .string("pin"))
        XCTAssertEqual(try element("map", in: runtime).style.image, "venue-preview:overview:3")
        XCTAssertEqual(runtime.value(of: "userLocation"), location)
        XCTAssertTrue(calls.actions.isEmpty)
    }

    func testMapsButtonClosesThenOpensVenueCoordinates() throws {
        let calls = Calls()
        let runtime = try screen(calls, title: .string("1 Ferry Building, San Francisco"))
        _ = try element("map", in: runtime)
        try changeMap(runtime, to: .record(["latitude": .double(37.7898), "longitude": .double(-122.4009)]))
        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["done", "https://maps.google.com/maps?q=37.795500,-122.393700"])
        XCTAssertEqual(runtime.value(of: "focusTarget"), .string("user"))
    }
}
