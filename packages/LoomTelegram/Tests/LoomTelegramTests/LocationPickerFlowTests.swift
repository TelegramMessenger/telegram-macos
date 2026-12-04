import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class LocationPickerFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "1. Chat picker opens without a header (map full bleed), the pin follows the user, the row is Send My Current Location / Locating..., the locate button hidden until a user location, and the Show nearby bar shows its spinner while venues load: testChatOpensFollowingTheUser",
        "2. A user location update: the first one fixes the venue search location, the map re-centres on the user (focus user) while the pin is down, the row shows Accurate to <distance of the accuracy>, the locate button shows located: testUserLocationFocusesAndFixesSearchLocation",
        "3. A left-mouse drag in the window raises the pin (drag event, legacy leftMouseDragged handler); the region change then lifts it (custom, nil: Send This Location / Locating...), the region end drops it on the pin coordinate; non-story custom picks are reverse geocoded (address, Unknown Location for an empty one), the locate button switches to locate and the nearby bar hides: testDragLiftsPinAndGeocodesTheDroppedSpot",
        "4. Region changes while the pin is down keep the user pick: testRegionChangeWithoutDragKeepsUser",
        "5. The locate button re-centres on the user and puts the pin down; the next region change is a user pick again: testLocateFollowsTheUserAgain",
        "6. Location denied (permission request failed or map could not locate): no search location, pin lifted, custom pick at the pin; in a story the failed request picks the pin even while expanded: testDeniedLocationPicksThePin",
        "7. The nearby bar does nothing while venues load (chat, also when expanded); expanding takes the user location, shows the search field, the venue rows or the empty state, ignores region events, resets the query; Hide nearby collapses to the user pick: testNearbyExpandsAndCollapses",
        "8. A click or scroll on the map strip while expanded collapses: to the user pick, or in a story with a raised pin to a custom pick at the pin: testMapStripCollapses",
        "9. Typing in the search field asks the venues source with the query: testSearchQueriesVenues",
        "10. Send current (row and Return) asks the chat confirmation first, then hands the selected location back and closes, once: testSendCurrentConfirmsThenSendsOnce",
        "11. Sending before any location waits for the first location and sends it then: testSendWaitsForLocation",
        "12. A venue tap (expanded) confirms and hands back that venue; places that cannot be sent do nothing: testVenueTapSendsTheVenue",
        "13. Story send skips the confirmation and prepares the sticker (storyVenue) before closing with the story result: testStorySendPreparesTheSticker",
        "14. Story choices (city, exact) replace the row when exact matches the pick; a tap hands the choice back once: testStoryChoicesPickOnce",
        "15. A story opened at a coordinate starts with the pin raised on it, a custom pick, the locate button visible and the map focused there; the bar says Search Places and is always shown: testStoryOpensAtCoordinate",
        "16. Business opened at a coordinate focuses there with the pin raised, titles Set This Location; select titles Select My/This Location; neither shows the nearby bar: testBusinessAndSelectTitles",
        "17. The close button closes without a result: testCloseButtonClosesWithoutResult",
        "18. The capabilities are app-only: testCapabilitiesRequireAppTrust",
        "19. Venue search (Swift session, no unit test: LoomTests cannot import LocationUI): resolves @foursquare once, asks requestChatContextResults with the chat peer at the search location, caches answers per query (per coordinate and query in a story), keeps the previous answer while a new one loads (not in a story), waits 0.2 s before an uncached non-empty query; the .loom contract (venues(location, query, ready) and the loading, searching, items record) is asserted in testUserLocationFocusesAndFixesSearchLocation, testNearbyExpandsAndCollapses, testSearchQueriesVenues, testStoryOpensAtCoordinate",
        "20. Result routing (Swift onResult, no unit test): a venue id hands back that place's TelegramMediaMap (nothing if the id is unknown), otherwise a plain map at the location; select and poll callers get selectCallback(map), chat and business sendPickedLocation(coordinate, venue), before the modal closes; story results reach the selection after the close; the result records are asserted in testSendCurrentConfirmsThenSendsOnce, testVenueTapSendsTheVenue, testStorySendPreparesTheSticker, testStoryChoicesPickOnce",
        "21. Story sticker (Swift storyVenue, no unit test): reverse geocode with a 2 s timeout, title from the place, street, city, country or Location, address from the place or the placemark, queryId and resultId of a tapped place; the call and its reply are asserted in testStorySendPreparesTheSticker",
        "22. The location permission request runs when the map opens; success shows the user on the map, failure reports denied with request true: testDeniedLocationPicksThePin",
        "23. Escape closes without a result (the modal default, no close handler): testCloseButtonClosesWithoutResult",
        "24. Analytics: chat.attach.location for chat, app.location_picker otherwise (host meta override), the captured context on the screen, the modal and the send confirmation; the file default is asserted in testChatOpensFollowingTheUser",
        "25. The modal is 360 wide and min(window height - 70, 500) tall, following window resizes through locationPicker.height; the map spans that height: testChatOpensFollowingTheUser",
        "26. Story choices (Swift session, no unit test: LoomTests cannot import LocationUI): legacy resolved the choices once per picked spot; the session keeps a finished lookup per coordinate, so a restarted locationPicker.storyChoices source hands back the resolved city and street at once instead of Location and a second geocode; the source contract is asserted in testStoryChoicesPickOnce and testStoryOpensAtCoordinate",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("LocationUI/Sources/LocationUI/Loom/location.picker.loom"), encoding: .utf8)
    }

    private static func spot(_ lat: Double, _ lon: Double, accuracy: Double? = nil) -> Value {
        var r: [String: Value] = ["latitude": .double(lat), "longitude": .double(lon)]
        if let accuracy { r["accuracy"] = .double(accuracy) }
        return .record(r)
    }

    private static func venue(_ id: String, sendable: Bool = true) -> Value {
        .record(["id": .string(id), "title": .string("T " + id), "address": .string("A " + id), "icon": .string(""), "color": .string("#008df2"), "sendable": .bool(sendable)])
    }

    private final class Harness {
        var calls: [String] = []
        var results: [Value] = []
        var venueArgs: [[Value]] = []
        var choiceArgs: [Value] = []
        var addressArgs: [Value] = []
        var venuesUpdate: ((Value) -> Void)?
        var choicesUpdate: ((Value) -> Void)?
        var addressUpdate: ((Value) -> Void)?
        var pendingConfirm: (() -> Void)?
        var pendingStory: (() -> Void)?
        let runtime: LoomRuntime

        init(_ test: LocationPickerFlowTests, state: [String: Value] = [:], confirmsAtOnce: Bool = false) throws {
            let libraries = LoomTelegramLibraries.registry()
            var box: Harness?
            libraries.implementSource("locationPicker.venues") { args, _, update in
                box?.venueArgs.append(args)
                box?.venuesUpdate = update
                return {}
            }
            libraries.implementSource("locationPicker.storyChoices") { args, _, update in
                box?.choiceArgs.append(args.first ?? .null)
                box?.choicesUpdate = update
                return {}
            }
            libraries.implementSource("locationPicker.address") { args, _, update in
                box?.addressArgs.append(args.first ?? .null)
                box?.addressUpdate = update
                update(.null)
                return {}
            }
            libraries.implementSource("locationPicker.height") { _, _, update in
                update(.double(500))
                return {}
            }
            libraries.implement("locationPicker.distance") { args in
                .string("\(args.first?.asInt ?? -1) m")
            }
            libraries.implementAction("locationPicker.focus") { args, _ in
                let target = args.first ?? .null
                if case let .record(r) = target {
                    box?.calls.append("focus:\(r["latitude"]?.asDouble ?? 0),\(r["longitude"]?.asDouble ?? 0)")
                } else {
                    box?.calls.append("focus:\(target.text)")
                }
            }
            libraries.implementAction("locationPicker.confirm") { args, call in
                let event = args[0].text
                let venue = args[1]
                box?.calls.append("confirm:\(venue == .null ? "nil" : venue.text)")
                box?.pendingConfirm = { call.send(event, [venue]) }
            }
            libraries.implementAction("locationPicker.storyVenue") { args, call in
                let event = args[0].text
                box?.calls.append("storyVenue:\(Harness.describe(args[1])):\(args[2] == .null ? "nil" : args[2].text)")
                box?.pendingStory = { call.send(event, []) }
            }
            libraries.implementAction("ui.done") { args, _ in
                let value = args.first ?? .null
                box?.results.append(value)
                box?.calls.append("done:\(Harness.describe(value))")
            }
            let document = try LoomCompiler.compile(try test.source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let env = DefaultEnvironment(strings: ["Location.Send.AccurateTo": "Accurate to %@"])
            runtime = LoomRuntime(document: document, environment: env, initialState: state, libraries: libraries, trust: .app)
            box = self
            runtime.activateSources()
            _ = runtime.flush()
            _ = runtime.handle("appear", [])
            _ = runtime.flush()
        }

        static func describe(_ value: Value) -> String {
            switch value {
            case .null:
                return "nil"
            case let .record(r):
                if let lat = r["latitude"]?.asDouble, let lon = r["longitude"]?.asDouble {
                    return "\(lat),\(lon)"
                }
                return r.keys.sorted().map { "\($0)=\(describe(r[$0] ?? .null))" }.joined(separator: ";")
            default:
                return value.text
            }
        }

        func find(_ id: String) -> Element? {
            var found: Element?
            func walk(_ e: Element) {
                if found != nil { return }
                if e.style.id == id { found = e; return }
                e.children.forEach(walk)
            }
            walk(runtime.root)
            return found
        }

        func texts(_ id: String) -> [String] {
            var out: [String] = []
            func walk(_ e: Element) {
                if !e.style.text.isEmpty { out.append(e.style.text) }
                e.children.forEach(walk)
            }
            find(id).map(walk)
            return out
        }

        private func imageName(_ element: Element) -> String {
            if !element.style.image.isEmpty { return element.style.image }
            return element.children.lazy.map(imageName).first { !$0.isEmpty } ?? ""
        }

        var pinState: String {
            guard let pin = find("pin"), pin.style.opacity > 0 else { return "hidden" }
            if find("pin-dot")?.style.opacity == 0 { return "user" }
            return find("pin-lift")?.style.offsetY == 0 ? "lifted" : "dropped"
        }

        var locateState: String {
            guard let locate = find("locate") else { return "hidden" }
            if locate.style.onTap == nil { return "disabled" }
            return imageName(locate) == "icon.locationMapLocated" ? "located" : "locate"
        }

        var mapKey: String {
            let parts = (find("map")?.style.image ?? "").split(separator: ":").map(String.init)
            guard parts.count == 3 else { return "" }
            return "locationPicker:\(parts[1]):\(pinState):\(locateState):\(parts[2])"
        }

        func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
            guard let el = find(id), let action = el.style.onTap else {
                XCTFail("no tappable \(id)", file: file, line: line)
                return
            }
            runtime.perform(action: action, on: el)
            _ = runtime.flush()
        }

        func map(_ fields: [String: Value], file: StaticString = #filePath, line: UInt = #line) {
            guard let el = find("map"), let action = el.style.onChange else {
                XCTFail("map has no onChange", file: file, line: line)
                return
            }
            runtime.perform(action: action, on: el, arguments: [.record(fields)])
            _ = runtime.flush()
        }

        func user(_ lat: Double, _ lon: Double, accuracy: Double = 65) {
            map(["event": .string("user"), "latitude": .double(lat), "longitude": .double(lon), "accuracy": .double(accuracy)])
        }

        func drag(to lat: Double, _ lon: Double) {
            map(["event": .string("drag")])
            map(["event": .string("will")])
            map(["event": .string("did"), "latitude": .double(lat), "longitude": .double(lon)])
        }

        func venues(_ items: [Value], loading: Bool = false, searching: Bool = false) {
            venuesUpdate?(.record(["loading": .bool(loading), "searching": .bool(searching), "items": .list(items)]))
            _ = runtime.flush()
        }

        func send(_ name: String, _ args: [Value] = []) {
            _ = runtime.handle(name, args)
            _ = runtime.flush()
        }

        func confirm() {
            let pending = pendingConfirm
            pendingConfirm = nil
            pending?()
            drain()
        }

        func storyDone() {
            pendingStory?()
            drain()
        }

        func drain() {
            var drained = false
            DispatchQueue.main.async { drained = true }
            while !drained {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            }
            _ = runtime.flush()
        }

        func state(_ name: String) -> Value { runtime.value(of: name) ?? .null }
        var pickKind: String { field("pick", "kind").text }
        var pickLocation: Value { field("pick", "location") }

        func field(_ name: String, _ key: String) -> Value {
            guard case let .record(r) = state(name) else { return .null }
            return r[key] ?? .null
        }
    }

    func testChatOpensFollowingTheUser() throws {
        XCTAssertEqual(Self.legacyBehaviour.count, 26)
        let h = try Harness(self)
        XCTAssertEqual(h.state("destination").text, "chat")
        XCTAssertEqual(h.runtime.document.meta["header"], .bool(false))
        XCTAssertEqual(h.runtime.document.meta["returnKey"], .string("sendCurrent"))
        XCTAssertEqual(h.runtime.document.meta["analytics"], .string("chat.attach.location"))
        XCTAssertEqual(h.runtime.document.meta["width"], .int(360))
        XCTAssertEqual(h.mapKey, "locationPicker:normal:user:hidden:500")
        XCTAssertEqual(h.texts("current"), ["Location.Send.MyLocation", "Location.Send.Locating"])
        XCTAssertNotNil(h.find("nearby"))
        XCTAssertTrue(h.texts("nearby").isEmpty)
        XCTAssertEqual(h.calls, [])
        XCTAssertFalse(h.venueArgs.last?[2].isTruthy ?? true)
        h.tap("nearby")
        XCTAssertEqual(h.state("mode").text, "normal")
    }

    func testUserLocationFocusesAndFixesSearchLocation() throws {
        let h = try Harness(self)
        h.user(10, 20, accuracy: 65)
        XCTAssertEqual(h.calls, ["focus:user"])
        XCTAssertEqual(Harness.describe(h.venueArgs.last?[0] ?? .null), "10.0,20.0")
        XCTAssertTrue(h.venueArgs.last?[2].isTruthy ?? false)
        XCTAssertEqual(h.texts("current"), ["Location.Send.MyLocation", "Accurate to 65 m"])
        h.map(["event": .string("will")])
        XCTAssertEqual(h.mapKey, "locationPicker:normal:user:located:500")
        h.user(11, 21, accuracy: 30)
        XCTAssertEqual(h.calls, ["focus:user", "focus:user"])
        XCTAssertEqual(Harness.describe(h.venueArgs.last?[0] ?? .null), "10.0,20.0")
    }

    func testDragLiftsPinAndGeocodesTheDroppedSpot() throws {
        let h = try Harness(self)
        h.user(10, 20)
        h.map(["event": .string("will")])
        h.venues([Self.venue("venue0")])
        h.map(["event": .string("drag")])
        XCTAssertTrue(h.state("pinRaised").isTruthy)
        XCTAssertEqual(h.pickKind, "user")
        h.map(["event": .string("will")])
        XCTAssertEqual(h.pickKind, "custom")
        XCTAssertEqual(h.pickLocation, .null)
        XCTAssertEqual(h.mapKey, "locationPicker:normal:lifted:locate:500")
        XCTAssertEqual(h.texts("current"), ["Location.Send.ThisLocation", "Location.Send.Locating"])
        XCTAssertNil(h.find("nearby"))
        h.map(["event": .string("did"), "latitude": .double(12), "longitude": .double(22)])
        XCTAssertEqual(Harness.describe(h.pickLocation), "12.0,22.0")
        XCTAssertEqual(h.mapKey, "locationPicker:normal:dropped:locate:500")
        XCTAssertEqual(Harness.describe(h.addressArgs.last ?? .null), "12.0,22.0")
        h.addressUpdate?(.string("1 Main St, Town"))
        _ = h.runtime.flush()
        XCTAssertEqual(h.texts("current"), ["Location.Send.ThisLocation", "1 Main St, Town"])
        h.addressUpdate?(.string(""))
        _ = h.runtime.flush()
        XCTAssertEqual(h.texts("current"), ["Location.Send.ThisLocation", "Location.Send.ThisLocation.Unknown"])
        h.user(10.5, 20.5)
        XCTAssertEqual(h.calls, ["focus:user"])
    }

    func testRegionChangeWithoutDragKeepsUser() throws {
        let h = try Harness(self)
        h.user(10, 20)
        h.map(["event": .string("will")])
        h.map(["event": .string("did"), "latitude": .double(12), "longitude": .double(22)])
        XCTAssertEqual(h.pickKind, "user")
        XCTAssertEqual(Harness.describe(h.pickLocation), "10.0,20.0")
        XCTAssertEqual(h.addressArgs.last, .null)
    }

    func testLocateFollowsTheUserAgain() throws {
        let h = try Harness(self)
        h.user(10, 20)
        h.drag(to: 12, 22)
        h.map(["event": .string("locate")])
        XCTAssertEqual(h.calls, ["focus:user", "focus:user"])
        XCTAssertFalse(h.state("pinRaised").isTruthy)
        h.map(["event": .string("will")])
        h.map(["event": .string("did"), "latitude": .double(10), "longitude": .double(20)])
        XCTAssertEqual(h.pickKind, "user")
        XCTAssertEqual(h.mapKey, "locationPicker:normal:user:located:500")
    }

    func testDeniedLocationPicksThePin() throws {
        let h = try Harness(self)
        h.map(["event": .string("denied"), "request": .bool(true), "latitude": .double(5), "longitude": .double(6)])
        XCTAssertTrue(h.state("pinRaised").isTruthy)
        XCTAssertEqual(h.pickKind, "custom")
        XCTAssertEqual(Harness.describe(h.pickLocation), "5.0,6.0")
        XCTAssertEqual(h.venueArgs.last?[0], .null)
        XCTAssertTrue(h.venueArgs.last?[2].isTruthy ?? false)

        let s = try Harness(self, state: ["destination": .string("story"), "story": .bool(true)])
        s.user(10, 20)
        s.tap("nearby")
        XCTAssertEqual(s.state("mode").text, "expanded")
        s.map(["event": .string("denied"), "request": .bool(false), "latitude": .double(5), "longitude": .double(6)])
        XCTAssertEqual(s.state("mode").text, "expanded")
        s.map(["event": .string("denied"), "request": .bool(true), "latitude": .double(5), "longitude": .double(6)])
        XCTAssertEqual(s.state("mode").text, "normal")
        XCTAssertEqual(Harness.describe(s.pickLocation), "5.0,6.0")
    }

    func testNearbyExpandsAndCollapses() throws {
        let h = try Harness(self)
        h.user(10, 20)
        h.map(["event": .string("will")])
        h.venues([], loading: true)
        h.tap("nearby")
        XCTAssertEqual(h.state("mode").text, "normal")
        h.venues([Self.venue("venue0"), Self.venue("venue1")])
        XCTAssertEqual(h.texts("nearby"), ["Location.Send.ShowNearby"])
        h.tap("nearby")
        XCTAssertEqual(h.state("mode").text, "expanded")
        XCTAssertEqual(Harness.describe(h.state("expandedLocation")), "10.0,20.0")
        XCTAssertEqual(h.mapKey, "locationPicker:expanded:hidden:disabled:500")
        XCTAssertNotNil(h.find("search"))
        XCTAssertEqual(h.texts("venue1"), ["T venue1", "A venue1"])
        XCTAssertEqual(h.texts("nearby"), ["Location.Send.HideNearby"])
        h.drag(to: 30, 40)
        XCTAssertEqual(h.pickKind, "user")
        XCTAssertTrue(h.state("pinRaised").isTruthy)
        h.venues([Self.venue("venue0")], loading: true)
        h.tap("nearby")
        XCTAssertEqual(h.state("mode").text, "expanded")
        h.venues([Self.venue("venue0"), Self.venue("venue1")])
        h.runtime.set("query", .string("pizza"))
        _ = h.runtime.flush()
        XCTAssertEqual(h.venueArgs.last?[1].text, "pizza")
        h.venues([], searching: true)
        XCTAssertNotNil(h.find("empty"))
        h.tap("nearby")
        XCTAssertEqual(h.state("mode").text, "normal")
        XCTAssertEqual(h.state("query").text, "")
        XCTAssertEqual(h.pickKind, "user")
        XCTAssertEqual(Harness.describe(h.pickLocation), "10.0,20.0")
    }

    func testMapStripCollapses() throws {
        let h = try Harness(self)
        h.user(10, 20)
        h.venues([Self.venue("venue0")])
        h.tap("nearby")
        h.map(["event": .string("collapse"), "latitude": .double(1), "longitude": .double(2)])
        XCTAssertEqual(h.state("mode").text, "normal")
        XCTAssertEqual(h.pickKind, "user")

        let s = try Harness(self, state: ["destination": .string("story"), "story": .bool(true)])
        s.user(10, 20)
        s.drag(to: 12, 22)
        s.tap("nearby")
        XCTAssertEqual(Harness.describe(s.state("expandedLocation")), "12.0,22.0")
        XCTAssertEqual(s.texts("nearby"), ["Location.Send.HideNearby"])
        s.map(["event": .string("collapse"), "latitude": .double(13), "longitude": .double(23)])
        XCTAssertEqual(s.state("mode").text, "normal")
        XCTAssertEqual(s.pickKind, "custom")
        XCTAssertEqual(Harness.describe(s.pickLocation), "13.0,23.0")
    }

    func testSearchQueriesVenues() throws {
        let h = try Harness(self)
        h.user(10, 20)
        h.venues([Self.venue("venue0")])
        h.tap("nearby")
        h.runtime.set("query", .string("cafe"))
        _ = h.runtime.flush()
        XCTAssertEqual(h.venueArgs.last?[1].text, "cafe")
        XCTAssertEqual(Harness.describe(h.venueArgs.last?[0] ?? .null), "10.0,20.0")
        h.venues([], searching: true)
        XCTAssertNotNil(h.find("empty"))
        XCTAssertNotNil(h.find("nearby"))
    }

    func testSendCurrentConfirmsThenSendsOnce() throws {
        let h = try Harness(self)
        h.user(10, 20)
        h.map(["event": .string("will")])
        h.tap("current")
        XCTAssertEqual(h.calls.last, "confirm:nil")
        XCTAssertTrue(h.results.isEmpty)
        h.confirm()
        XCTAssertEqual(h.calls.last, "done:kind=location;location=10.0,20.0;venue=nil")
        h.send("sendCurrent")
        h.confirm()
        XCTAssertEqual(h.results.count, 1)
        XCTAssertEqual(h.calls.filter { $0.hasPrefix("confirm") }.count, 1)
    }

    func testSendWaitsForLocation() throws {
        let h = try Harness(self)
        h.send("sendCurrent")
        h.confirm()
        XCTAssertTrue(h.results.isEmpty)
        h.user(10, 20)
        XCTAssertTrue(h.results.isEmpty)
        h.map(["event": .string("will")])
        XCTAssertEqual(h.calls.last, "done:kind=location;location=10.0,20.0;venue=nil")
        XCTAssertEqual(h.results.count, 1)
    }

    func testVenueTapSendsTheVenue() throws {
        let h = try Harness(self)
        h.user(10, 20)
        h.venues([Self.venue("venue0", sendable: false), Self.venue("venue1")])
        h.tap("nearby")
        h.tap("venue0")
        XCTAssertFalse(h.calls.contains { $0.hasPrefix("confirm") })
        h.tap("venue1")
        XCTAssertEqual(h.calls.last, "confirm:venue1")
        h.confirm()
        XCTAssertEqual(h.calls.last, "done:kind=location;location=10.0,20.0;venue=venue1")
    }

    func testStorySendPreparesTheSticker() throws {
        let h = try Harness(self, state: ["destination": .string("story"), "story": .bool(true)])
        h.drag(to: 12, 22)
        XCTAssertEqual(Harness.describe(h.choiceArgs.last ?? .null), "12.0,22.0")
        h.tap("current")
        XCTAssertFalse(h.calls.contains { $0.hasPrefix("confirm") })
        XCTAssertEqual(h.calls.last, "storyVenue:12.0,22.0:nil")
        XCTAssertTrue(h.results.isEmpty)
        h.storyDone()
        XCTAssertEqual(h.calls.last, "done:kind=story")
        h.tap("current")
        XCTAssertEqual(h.calls.filter { $0.hasPrefix("storyVenue") }.count, 1)
    }

    func testStoryChoicesPickOnce() throws {
        let h = try Harness(self, state: ["destination": .string("story"), "story": .bool(true)])
        h.drag(to: 12, 22)
        let exact: Value = .record(["id": .string("exact"), "title": .string("Main St, Town"), "subtitle": .string("Street"), "latitude": .double(12), "longitude": .double(22)])
        let city: Value = .record(["id": .string("city"), "title": .string("Town, Land"), "subtitle": .string("City"), "latitude": .double(12.5), "longitude": .double(22.5)])
        h.choicesUpdate?(.record(["exact": .record(["id": .string("exact"), "title": .string("x"), "subtitle": .string("y"), "latitude": .double(1), "longitude": .double(2)]), "city": .null]))
        _ = h.runtime.flush()
        XCTAssertNotNil(h.find("current"))
        h.choicesUpdate?(.record(["exact": exact, "city": city]))
        _ = h.runtime.flush()
        XCTAssertNil(h.find("current"))
        XCTAssertEqual(h.texts("choice-city"), ["Town, Land", "City"])
        XCTAssertEqual(h.texts("choice-exact"), ["Main St, Town", "Street"])
        h.tap("choice-city")
        XCTAssertEqual(h.calls.last, "done:id=city;kind=choice")
        h.tap("choice-exact")
        XCTAssertEqual(h.results.count, 1)
    }

    func testStoryOpensAtCoordinate() throws {
        let h = try Harness(self, state: [
            "destination": .string("story"), "story": .bool(true), "pinRaised": .bool(true), "locateHidden": .bool(false),
            "initialFocus": Self.spot(12, 22),
            "pick": .record(["kind": .string("custom"), "location": Self.spot(12, 22, accuracy: 0)]),
        ])
        XCTAssertEqual(h.calls, ["focus:12.0,22.0"])
        XCTAssertEqual(h.mapKey, "locationPicker:normal:dropped:locate:500")
        XCTAssertEqual(Harness.describe(h.choiceArgs.last ?? .null), "12.0,22.0")
        XCTAssertEqual(h.texts("nearby"), ["Location.ModalController.SearchPlaces"])
        XCTAssertEqual(h.texts("current"), ["Location.SelectThisLocation", "Location.Send.Locating"])
        XCTAssertEqual(h.addressArgs.last, .null)
        h.user(10, 20)
        XCTAssertEqual(h.calls, ["focus:12.0,22.0"])
        h.venues([], loading: true)
        XCTAssertEqual(h.texts("nearby"), ["Location.ModalController.SearchPlaces"])
        h.tap("nearby")
        XCTAssertEqual(h.state("mode").text, "expanded")
        XCTAssertEqual(Harness.describe(h.venueArgs.last?[0] ?? .null), "12.0,22.0")
    }

    func testBusinessAndSelectTitles() throws {
        let b = try Harness(self, state: ["destination": .string("business"), "pinRaised": .bool(true), "initialFocus": Self.spot(12, 22)])
        XCTAssertEqual(b.calls, ["focus:12.0,22.0"])
        XCTAssertEqual(b.texts("current").first, "Location.Set.Location")
        b.map(["event": .string("will")])
        b.map(["event": .string("did"), "latitude": .double(12), "longitude": .double(22)])
        XCTAssertEqual(b.pickKind, "custom")
        XCTAssertEqual(b.texts("current").first, "Location.Set.Location")
        b.user(10, 20)
        XCTAssertEqual(b.calls, ["focus:12.0,22.0"])
        b.venues([Self.venue("venue0")])
        XCTAssertNil(b.find("nearby"))

        let s = try Harness(self, state: ["destination": .string("select")])
        XCTAssertEqual(s.texts("current").first, "Location.SelectMyLocation")
        s.user(10, 20)
        s.venues([Self.venue("venue0")])
        XCTAssertNil(s.find("nearby"))
        s.drag(to: 12, 22)
        XCTAssertEqual(s.texts("current").first, "Location.SelectThisLocation")
    }

    func testCloseButtonClosesWithoutResult() throws {
        let h = try Harness(self)
        XCTAssertFalse(h.runtime.document.handlers.contains { $0.name == "close" })
        h.tap("dismiss")
        XCTAssertEqual(h.calls, ["done:nil"])
    }

    func testLocateButtonFollowsTheUserAndLowersThePin() throws {
        let h = try Harness(self)
        h.user(10, 20)
        h.map(["event": .string("will")])
        h.drag(to: 12, 22)
        XCTAssertEqual(h.pinState, "dropped")
        XCTAssertEqual(h.locateState, "locate")
        h.tap("locate")
        XCTAssertEqual(h.calls, ["focus:user", "focus:user"])
        XCTAssertFalse(h.state("pinRaised").isTruthy)
    }

    func testCapabilitiesRequireAppTrust() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }
}
