import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class LiveLocationFlowTests: XCTestCase {
    private final class Calls {
        var messages: [Value] = []
        var actions: [String] = []
        var update: ((Value) -> Void)?
        var cancelled = false
    }

    private func coordinate(_ latitude: Double, _ longitude: Double) -> Value {
        .record(["latitude": .double(latitude), "longitude": .double(longitude)])
    }

    private func screen(_ calls: Calls, message: String = "") throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("LocationUI/Sources/LocationUI/Loom/location.livepreview.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("location.livePreview") { arguments, _, update in
            calls.messages.append(contentsOf: arguments)
            guard arguments.first?.text.isEmpty == false else { return {} }
            calls.update = update
            return { calls.cancelled = true }
        }
        libraries.implementAction("ui.done") { _, _ in calls.actions.append("done") }
        libraries.implementAction("navigate.link") { arguments, _ in calls.actions.append(arguments[0].text) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "LocationPreview.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("LocationPreview.OpenInMaps"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertNil(document.meta["returnKey"])
        XCTAssertEqual(document.meta["analytics"], .string("chat.location_preview"))
        let runtime = LoomRuntime(document: document, initialState: [
            "message": .string(message),
            "coordinate": coordinate(37.7749, -122.4194),
        ], libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func map(in runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == "map" { return element }
            return element.children.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(runtime.root))
    }

    func testStaticPreviewOpensGoogleMapsAndCloses() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(calls.messages, [.string("")])
        XCTAssertNil(calls.update)
        XCTAssertEqual(try map(in: runtime).style.image, "location-preview:37.7749,-122.4194,0,0")
        XCTAssertTrue(calls.actions.isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["done", "https://maps.google.com/maps?q=37.774900,-122.419400"])
        XCTAssertEqual(runtime.value(of: "coordinate"), coordinate(37.7749, -122.4194))
    }

    func testLiveCoordinatesAndAuthorUpdatesKeepTheLatestMapPosition() throws {
        let calls = Calls()
        var runtime: LoomRuntime? = try screen(calls, message: "123_0_456")
        XCTAssertEqual(calls.messages, [.string("123_0_456")])
        let update = try XCTUnwrap(calls.update)
        let moved = coordinate(-33.8687654, 151.2093767)
        update(.record(["coordinate": moved, "revision": .int(1)]))
        XCTAssertEqual(try map(in: XCTUnwrap(runtime)).style.image, "location-preview:-33.8687654,151.2093767,1,0")

        update(.record(["coordinate": moved, "revision": .int(2)]))
        XCTAssertEqual(try map(in: XCTUnwrap(runtime)).style.image, "location-preview:-33.8687654,151.2093767,2,0")

        update(.record(["coordinate": .null, "revision": .int(3)]))
        XCTAssertEqual(try map(in: XCTUnwrap(runtime)).style.image, "location-preview:-33.8687654,151.2093767,3,0")
        XCTAssertEqual(runtime?.value(of: "coordinate"), moved)
        XCTAssertEqual(runtime?.handle("primary"), true)
        XCTAssertEqual(calls.actions, ["done", "https://maps.google.com/maps?q=-33.868765,151.209377"])

        runtime = nil
        XCTAssertTrue(calls.cancelled)
    }

    func testAnnotationPressRequestsRecenteringWithoutLeavingThePreview() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let pin = try map(in: runtime)
        let activate = try XCTUnwrap(pin.style.onChange)
        runtime.perform(action: activate, on: pin, arguments: [.bool(true)])
        runtime.perform(action: activate, on: pin, arguments: [.bool(true)])
        XCTAssertEqual(try map(in: runtime).style.image, "location-preview:37.7749,-122.4194,0,2")
        XCTAssertEqual(runtime.value(of: "recenter"), .int(2))
        XCTAssertEqual(runtime.value(of: "coordinate"), coordinate(37.7749, -122.4194))
        XCTAssertEqual(calls.actions, [])
    }
}
