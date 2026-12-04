import CoreLocation
@testable import LocationPickerFixture
import LoomCore
import LoomTelegram
import LoomUI

func locationPickerExamples() -> [ScreenExample] {
    let spot = CLLocation(latitude: 12, longitude: 22)
    let location: Value = .record(["latitude": 12.0, "longitude": 22.0, "accuracy": 15.0])
    let userPick: Value = .record(["kind": "user", "location": location])
    let customPick: Value = .record(["kind": "custom", "location": location])
    let expanded: [String: Value] = ["mode": "expanded", "expandedLocation": location, "searchLocation": location, "searchReady": true]
    let rtl = FixtureDomain.strings[3]
    let long = FixtureDomain.strings[2]
    func place(_ id: String, _ title: String, _ address: String?, _ type: String?) -> ChatContextResult {
        let map = TelegramMediaMap(venue: MapVenue(title: title, address: address, type: type))
        return .externalReference(.init(queryId: .min, id: id, message: .mapLocation(map, nil)))
    }
    let one = place("a_b", long, rtl, "food/cafe")
    let internalResult = ChatContextResult.internalReference(.init(queryId: 1, id: "hidden", message: .mapLocation(.init(venue: nil), nil)))
    let places = [
        internalResult, one, .externalReference(.init(queryId: 1, id: "text", message: .text)),
        .externalReference(.init(queryId: 1, id: "pin", message: .mapLocation(.init(venue: nil), nil))),
        place("rtl", rtl, nil, nil), place("empty", "", "", ""), place("unknown", long, long, "unlisted/category"),
        place("street", "Street", "1 Main St", "travel/hotel_bar"),
    ]
    func mark(_ street: String?, _ city: String?, _ country: String?, code: String? = nil) -> ReverseGeocodedPlacemark {
        ReverseGeocodedPlacemark(street: street, city: city, country: country, countryCode: code, state: nil)
    }
    func example(_ name: String, _ destination: SelectLocationDestination = .chat, state: [String: Value] = [:],
                 results: [ChatContextResult] = [], loading: Bool = false, answerQuery: String = "",
                 placemark: ReverseGeocodedPlacemark? = nil, offerCity: Bool = false, height: Value = 500) -> ScreenExample {
        let initial = LocationPickerLoomLibrary.initialState(destination).merging(state) { $1 }
        return ScreenExample(name: name, state: initial,
                             functions: ["locationPicker.height": height, "locationPicker.distance": "15 meters"],
                             events: ["appear": [], "sendCurrent": [], "mapEvent": [.record(["event": "will"])]]) { log in
            let session = LocationPickerSession()
            let libraries = LocationPickerLoomLibrary.addressLibrary(placemark)
            libraries.implementSource("locationPicker.venues") { _, _, update in
                update(LocationPickerLoomLibrary.page(results, loading: loading, query: answerQuery, session: session))
                return {}
            }
            libraries.implementSource("locationPicker.storyChoices") { args, _, update in
                let exact = args.first == .null ? nil : StoryLocationChoice.exact(spot, placemark: placemark)
                let city = offerCity ? placemark.flatMap { StoryLocationChoice.city((12.5, 22.5), near: spot, placemark: $0) } : nil
                session.choices = StoryLocationChoices(exact: exact, city: city)
                update(.record(["exact": LocationPickerLoomLibrary.choiceRecord(exact, id: "exact"),
                                "city": LocationPickerLoomLibrary.choiceRecord(city, id: "city")]))
                return {}
            }
            libraries.implementAction("locationPicker.confirm") { args, call in call.send(args[0].text, [args[1]]) }
            libraries.implementAction("locationPicker.storyVenue") { args, call in call.send(args[0].text, []) }
            let ui = LoomLibraries([LoomTelegramLibraries.ui])
            ui.implementAction("ui.done") { args, call in
                guard case let .record(fields)? = args.first else { return }
                if fields["kind"]?.text == "choice" {
                    LocationPickerLoomLibrary.finishChoice(fields, session: session, view: call.origin as? LoomView) { venue, title, country in
                        log.effect("selectedChoice", [.double(venue.latitude), .double(venue.longitude), .string(title), country.map(Value.string) ?? .null])
                    }
                } else if let id = fields["venue"]?.asString, let venue = session.venues[id] {
                    log.effect("selectedVenue", [.string(String(venue.queryId)), .string(venue.resultId)])
                }
            }
            return libraries.merged(with: ui)
        }
    }
    return [
        example("chat-loading", loading: true),
        example("chat-empty", state: ["pick": userPick]),
        example("query-pending", state: ["query": "pending"], loading: true),
        example("one", state: expanded, results: [one]),
        example("many", state: expanded, results: places, answerQuery: "search"),
        example("internal-only", state: expanded, results: [internalResult]),
        example("internal-only-collapsed", results: [internalResult]),
        example("empty-search-answer", state: expanded, answerQuery: "no matches"),
        example("previous-search-while-loading", state: ["pick": userPick], loading: true, answerQuery: "old"),
        example("no-address", state: ["pick": customPick], placemark: mark(nil, nil, nil)),
        example("empty-address-parts", state: ["pick": customPick], placemark: mark("", nil, "")),
        example("long-rtl-address", state: ["pick": customPick], placemark: mark(long, rtl, "")),
        example("business", .business(spot.coordinate), height: 315),
        example("business-invalid-coordinate", .business(.init(latitude: 92, longitude: 22))),
        example("business-no-coordinate", .business(nil)),
        example("select", .select),
        example("story-invalid-coordinate", .story(.init(latitude: 92, longitude: 22))),
        example("story-no-coordinate", .story(nil)),
        example("story-exact", .story(spot.coordinate)),
        example("story-country", .story(spot.coordinate), placemark: mark(nil, nil, rtl)),
        example("story-empty-street", .story(spot.coordinate), placemark: mark("", nil, "")),
        example("story-city", .story(spot.coordinate), placemark: mark(long, rtl, "", code: "GB"), offerCity: true),
        example("story-venue", .story(spot.coordinate), state: expanded, results: [one]),
        example("choice-at-other-coordinate", .story(.init(latitude: 11, longitude: 21)), placemark: mark("Street", nil, nil)),
    ]
}
