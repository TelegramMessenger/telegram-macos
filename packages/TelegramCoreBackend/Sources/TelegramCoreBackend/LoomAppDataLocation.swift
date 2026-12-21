import CoreLocation
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

private struct GeocodedPlace: Equatable { let street, city, country, countryCode, state: String? }

private func geocodeSignal<T>(_ run: @escaping (CLGeocoder, @escaping ([CLPlacemark]?, Error?) -> Void) -> Void, transform: @escaping (CLPlacemark) -> T?) -> Signal<T?, NoError> {
    Signal { subscriber in
        let geocoder = CLGeocoder()
        run(geocoder) { placemarks, _ in subscriber.putNext(placemarks?.first.flatMap(transform)); subscriber.putCompletion() }
        return ActionDisposable { geocoder.cancelGeocode() }
    }
}

private func reverseGeocode(latitude: Double, longitude: Double) -> Signal<GeocodedPlace?, NoError> {
    geocodeSignal({ $0.reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude), completionHandler: $1) }) {
        GeocodedPlace(street: $0.thoroughfare, city: $0.locality, country: $0.country, countryCode: $0.isoCountryCode, state: $0.administrativeArea)
    }
}

private func geocodeAddress(_ address: String) -> Signal<(Double, Double)?, NoError> {
    geocodeSignal({ $0.geocodeAddressString(address, completionHandler: $1) }) { $0.location.map { ($0.coordinate.latitude, $0.coordinate.longitude) } }
}

private func coordinate(from value: Value) -> CLLocationCoordinate2D? {
    guard case let .record(r) = value, let lat = r["latitude"]?.asDouble, let lon = r["longitude"]?.asDouble else { return nil }
    let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
    return CLLocationCoordinate2DIsValid(coord) ? coord : nil
}

private func addressRecord(_ p: GeocodedPlace) -> Value {
    .record(["street": p.street.map(Value.string) ?? .null, "city": p.city.map(Value.string) ?? .null, "country": p.country.map(Value.string) ?? .null])
}

final class LoomLocationSession {
    private struct StoryChoice { let venue: LoomLocationVenue, place: GeocodedPlace? }
    private let engine: TelegramEngine, hooks: LoomAppDataAccountHooks
    private weak var host: (any LoomLocationPickerHost)?
    private let bot = Promise<PeerId?>(), storyDisposable = MetaDisposable()
    private var cache: [String: ChatContextResultCollection] = [:], venues: [String: LoomLocationVenue] = [:]
    private var resolvedChoices: [String: (exact: StoryChoice?, city: StoryChoice?)] = [:]

    init(engine: TelegramEngine, hooks: LoomAppDataAccountHooks, host: any LoomLocationPickerHost) {
        (self.engine, self.hooks, self.host) = (engine, hooks, host)
        bot.set(.single(nil) |> then(engine.peers.resolvePeerByName(name: "foursquare", referrer: nil) |> mapToSignal { result -> Signal<PeerId?, NoError> in
            switch result { case .progress: return .never(); case let .result(peer): return .single(peer?._asPeer().id) }
        }))
    }
    deinit { storyDisposable.dispose() }

    private func venueRecord(_ collection: ChatContextResultCollection?, loading: Bool, query: String, cached: Bool = false, call: LoomCall) -> Value {
        var newVenues: [String: LoomLocationVenue] = [:], icons: [String: ImageMediaReference] = [:]
        let items: [Value] = (collection?.results ?? []).map { result in
            let id = "\(result.queryId)_\(result.id)"
            guard case .externalReference = result else { return .record(["reference": "internal", "id": .string(id)]) }
            guard case let .mapLocation(media, _) = result.message else { return .record(["reference": "external", "id": .string(id)]) }
            let venue = media.venue, addr = media.address
            newVenues[id] = LoomLocationVenue(latitude: media.latitude, longitude: media.longitude, venueId: venue?.id, title: venue?.title, address: venue?.address, provider: venue?.provider, type: venue?.type, country: addr?.country, state: addr?.state, city: addr?.city, street: addr?.street, queryId: result.queryId, resultId: result.id)
            var record: [String: Value] = ["reference": "external", "id": .string(id), "message": "mapLocation"]
            if let title = venue?.title { record["title"] = .string(title) }
            if let address = venue?.address { record["address"] = .string(address) }
            if let venueType = venue?.type {
                let key = "venue:\(venueType)"
                let resource = HttpReferenceMediaResource(url: "https://ss3.4sqi.net/img/categories_v2/\(venueType)_88.png", size: nil)
                let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 60, height: 60), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(resource.url.hashValue)), representations: [rep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                icons[key] = .standalone(media: image)
                record["icon"] = .string("media:\(key)"); record["type"] = .string(venueType); record["colorHash"] = .int(Int(persistentHash32(venueType)))
            }
            return .record(record)
        }
        if !newVenues.isEmpty { venues.merge(newVenues) { $1 }; host?.locationMergeVenues(newVenues) }
        if !icons.isEmpty { hooks.presentImages(LoomAppDataImages(icons), call) }
        return .record(["loading": .bool(loading), "cached": .bool(cached), "query": .string(query), "items": .list(items)])
    }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        switch requestRead.fields {
        case .locationVenues(let inputLocation, let inputQuery, let inputReady):
            guard inputReady else { emit(venueRecord(nil, loading: true, query: "", call: call)); return {} }
            let location = coordinate(from: (inputLocation.map(Value.record) ?? .null)), query = inputQuery
            let isStory = host?.locationIsStory == true, peerId = PeerId(host?.locationPeerId ?? engine.account.peerId.toInt64())
            let signal = bot.get() |> deliverOnMainQueue |> mapToSignal { [weak self] botId -> Signal<Value, NoError> in
                guard let self else { return .complete() }
                guard let botId, let location else { return .single(self.venueRecord(nil, loading: botId == nil, query: "", call: call)) }
                let key = isStory ? "\(location.latitude),\(location.longitude):\(query)" : query
                if let cached = self.cache[key] { return .single(self.venueRecord(cached, loading: false, query: query, cached: true, call: call)) }
                let first = self.venueRecord(nil, loading: true, query: query, call: call)
                let request = self.engine.messages.requestChatContextResults(botId: botId, peerId: peerId, query: query, location: .single((location.latitude, location.longitude)), offset: "")
                    |> `catch` { _ -> Signal<RequestChatContextResultsResult?, NoError> in .complete() } |> deliverOnMainQueue
                    |> map { [weak self] result -> Value in
                        guard let self else { return .null }
                        self.cache[key] = result?.results
                        return self.venueRecord(result?.results, loading: false, query: query, call: call)
                    }
                return .single(first) |> then(request)
            }
            return signal.start(next: emit).dispose
        case .locationStoryChoices(let inputLocation):
            let location = coordinate(from: (inputLocation.map(Value.record) ?? .null)).map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
            let key = location.map { "\($0.coordinate.latitude),\($0.coordinate.longitude)" }
            func record(_ c: StoryChoice?, id: String) -> Value {
                guard let c else { return .null }
                return .record(["id": .string(id), "placemark": c.place.map(addressRecord) ?? .null, "latitude": .double(c.venue.latitude), "longitude": .double(c.venue.longitude)])
            }
            let deliver: (StoryChoice?, StoryChoice?) -> Void = { [weak host] exact, city in
                host?.locationSetChoices(exact: exact?.venue, city: city?.venue)
                emit(.record(["exact": record(exact, id: "exact"), "city": record(city, id: "city")]))
            }
            if let key, let cached = resolvedChoices[key] { deliver(cached.exact, cached.city); return {} }
            guard let location, CLLocationCoordinate2DIsValid(location.coordinate) else { deliver(nil, nil); return {} }
            func exactChoice(_ p: GeocodedPlace?) -> StoryChoice {
                StoryChoice(venue: LoomLocationVenue(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, country: p?.countryCode, state: p?.state, city: p?.city, street: p?.street), place: p)
            }
            let initial = (exactChoice(nil), StoryChoice?.none)
            let lookup = reverseGeocode(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude) |> mapToSignal { p -> Signal<(StoryChoice?, StoryChoice?), NoError> in
                guard let p else { return .complete() }
                let exact = exactChoice(p)
                guard let city = p.city, !city.isEmpty else { return .single((exact, nil)) }
                let query = [city, p.state, p.country].compactMap { $0 }.joined(separator: ", ")
                return .single((exact, nil)) |> then(geocodeAddress(query) |> map { center in
                    let cityChoice = center.flatMap { c -> StoryChoice? in
                        let loc = CLLocation(latitude: c.0, longitude: c.1)
                        guard CLLocationCoordinate2DIsValid(loc.coordinate), loc.distance(from: location) < 1_000_000 else { return nil }
                        return StoryChoice(venue: LoomLocationVenue(latitude: c.0, longitude: c.1, country: p.countryCode, state: p.state, city: city), place: p)
                    }
                    return (exact, cityChoice)
                })
            }
            var lookups = 0, latest: (StoryChoice?, StoryChoice?) = (nil, nil)
            return ((.single(initial) |> then(lookup)) |> deliverOnMainQueue).start(next: { value in
                lookups += 1; latest = value; deliver(value.0, value.1)
            }, completed: { [weak self] in if lookups > 1, let key { self?.resolvedChoices[key] = latest } }).dispose
        case .locationAddress(let inputLocation):
            emit(.null)
            guard let location = coordinate(from: (inputLocation.map(Value.record) ?? .null)) else { return {} }
            return (reverseGeocode(latitude: location.latitude, longitude: location.longitude) |> deliverOnMainQueue).start(next: { if let p = $0 { emit(addressRecord(p)) } }).dispose
        default: return {}
        }
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host else { return }
        switch requestAction.fields {
        case .locationFocus(let inputTarget, let inputSpan, let inputAnimated):
            let coord = coordinate(from: inputTarget)
            host.locationFocus(latitude: coord?.latitude, longitude: coord?.longitude, span: inputSpan, animated: inputAnimated)
        case .locationZoom(let inputFactor):
            host.locationZoom(factor: inputFactor)
        case .locationConfirm(let inputEvent, let inputVenue):
            let event = inputEvent, venue = (inputVenue.map(Value.string) ?? .null)
            host.locationConfirmSend { call.send(event, [venue]) }
        case .locationStoryVenue(let inputEvent, let inputLocation, let inputVenue):
            let event = inputEvent, coord = coordinate(from: (inputLocation.map(Value.record) ?? .null)), venueId = (inputVenue.map(Value.string) ?? .null) == .null ? nil : (inputVenue ?? "")
            let base: LoomLocationVenue
            if let venueId { guard let v = venues[venueId] else { return }; base = v }
            else if let coord { base = LoomLocationVenue(latitude: coord.latitude, longitude: coord.longitude) }
            else { return }
            let placemark = reverseGeocode(latitude: base.latitude, longitude: base.longitude) |> timeout(2, queue: .mainQueue(), alternate: .single(nil)) |> take(1) |> deliverOnMainQueue
            storyDisposable.set(placemark.start(next: { [weak host] p in
                let result = LoomLocationVenue(latitude: base.latitude, longitude: base.longitude, venueId: base.venueId, title: base.title, address: base.address, provider: base.provider, type: base.type, country: base.country ?? p?.countryCode, state: base.country != nil ? base.state : p?.state, city: base.country != nil ? base.city : p?.city, street: base.country != nil ? base.street : p?.street, queryId: base.queryId, resultId: base.resultId)
                host?.locationSetStoryResult(result, country: p?.countryCode)
                call.send(event, [base.title.map(Value.string) ?? .null, p.map(addressRecord) ?? .null])
            }))
        default: break
        }
    }
}

extension LoomAppDataAccountBackend {
    private func locationSession(_ call: LoomCall) -> LoomLocationSession? {
        guard let host = hooks.hostObject("locationPicker.host", call) as? any LoomLocationPickerHost else { return nil }
        return locationSessions.object(forKey: host) ?? { let s = LoomLocationSession(engine: engine, hooks: hooks, host: host); locationSessions.setObject(s, forKey: host); return s }()
    }
    func startLocationPicker(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        locationSession(call)?.observe(requestRead, call, emit) ?? {}
    }
    func performLocationPicker(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        locationSession(call)?.perform(requestAction, call)
    }
}
