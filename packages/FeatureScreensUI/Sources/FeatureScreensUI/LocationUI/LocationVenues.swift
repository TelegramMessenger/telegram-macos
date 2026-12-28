import TelegramUtils
import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

func locationPoint(_ value: Value) -> PlatformCoordinate? {
    guard case let .record(point) = value, let latitude = point["latitude"]?.asDouble, let longitude = point["longitude"]?.asDouble else { return nil }
    return PlatformCoordinate(latitude: latitude, longitude: longitude)
}

private func addressRecord(_ place: PlatformPlace?) -> Value {
    ["street": .optionalString(place?.street), "city": .optionalString(place?.city), "country": .optionalString(place?.country)]
}

private func address(_ place: PlatformPlace?, street: Bool = true) -> MapGeoAddress? {
    place?.countryCode.map { MapGeoAddress(country: $0, state: place?.state, city: place?.city, street: street ? place?.street : nil) }
}

extension LocationPickerHost {
    struct StoryChoice {
        let venue: MediaArea.Venue, place: PlatformPlace?

        init(_ point: PlatformCoordinate, _ place: PlatformPlace?, street: Bool = true) {
            venue = MediaArea.Venue(latitude: point.latitude, longitude: point.longitude, venue: nil, address: address(place, street: street), queryId: nil, resultId: nil)
            self.place = place
        }

        func record(_ id: String) -> Value {
            ["id": .string(id), "placemark": place.map(addressRecord) ?? .null, "latitude": .double(venue.latitude), "longitude": .double(venue.longitude)]
        }
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read.fields {
        case let .locationVenues(location, query, ready):
            guard ready else { emit(venueRecords(nil, loading: true, query: "")); return {} }
            return observeVenues(location.flatMap { locationPoint(.record($0)) }, query).start(next: emit).dispose
        case let .locationStoryChoices(location):
            return observeChoices(location.flatMap { locationPoint(.record($0)) }) { emit(LoomAppDataUpdate($0)) }
        case let .locationAddress(location):
            emit(LoomAppDataUpdate(.null))
            guard let point = location.flatMap({ locationPoint(.record($0)) }) else { return {} }
            return (reverseGeocodeLocation(latitude: point.latitude, longitude: point.longitude) |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate(addressRecord($0))) }).dispose
        default: return nil
        }
    }

    private func venueRecords(_ collection: ChatContextResultCollection?, loading: Bool, query: String, cached: Bool = false, failed: Bool = false) -> LoomAppDataUpdate {
        var icons: [String: ImageMediaReference] = [:]
        let items: [Value] = (collection?.results ?? []).map { result in
            let id = "\(result.queryId)_\(result.id)"
            guard case .externalReference = result else { return ["reference": "internal", "id": .string(id)] }
            guard case let .mapLocation(media, _) = result.message else { return ["reference": "external", "id": .string(id)] }
            let venue = media.venue
            venues[id] = MediaArea.Venue(latitude: media.latitude, longitude: media.longitude, venue: venue, address: media.address, queryId: result.queryId, resultId: result.id)
            var record: LoomRecord = ["reference": "external", "id": .string(id), "message": "mapLocation"]
            if let title = venue?.title { record["title"] = .string(title) }
            if let address = venue?.address { record["address"] = .string(address) }
            if let type = venue?.type {
                let key = "venue:\(type)", resource = HttpReferenceMediaResource(url: "https://ss3.4sqi.net/img/categories_v2/\(type)_88.png", size: nil)
                let icon = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 60, height: 60), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                icons[key] = .standalone(media: TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(resource.url.hashValue)), representations: [icon], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))
                record["icon"] = .string("media:\(key)")
                record["type"] = .string(type)
                record["colorHash"] = .int(Int(persistentHash32(type)))
            }
            return .record(record)
        }
        return LoomAppDataUpdate(["loading": .bool(loading), "cached": .bool(cached), "failed": .bool(failed), "query": .string(query), "items": .list(items)], native: LoomAppDataImages(icons))
    }

    private func observeVenues(_ point: PlatformCoordinate?, _ query: String) -> Signal<LoomAppDataUpdate, NoError> {
        bot.get() |> deliverOnMainQueue |> mapToSignal { [weak self] resolved -> Signal<LoomAppDataUpdate, NoError> in
            guard let self else { return .complete() }
            guard let resolved, let point else { return .single(venueRecords(nil, loading: resolved == nil, query: "")) }
            guard let botId = resolved else { return .single(venueRecords(nil, loading: false, query: query, failed: true)) }
            let key = destination.isStory ? "\(point.latitude),\(point.longitude):\(query)" : query
            if let cached = results[key] { return .single(venueRecords(cached, loading: false, query: query, cached: true)) }
            let request = context.engine.messages.requestChatContextResults(botId: botId, peerId: chatId, query: query, location: .single((point.latitude, point.longitude)), offset: "")
                |> deliverOnMainQueue
                |> map { [weak self] result -> LoomAppDataUpdate in
                    guard let self else { return LoomAppDataUpdate(.null) }
                    results[key] = result?.results
                    return venueRecords(result?.results, loading: false, query: query)
                }
                |> `catch` { [weak self] _ -> Signal<LoomAppDataUpdate, NoError> in
                    .single(self?.venueRecords(nil, loading: false, query: query, failed: true) ?? LoomAppDataUpdate(.null))
                }
            return .single(venueRecords(nil, loading: true, query: query)) |> then(request)
        }
    }

    private func observeChoices(_ point: PlatformCoordinate?, _ emit: @escaping (Value) -> Void) -> () -> Void {
        let deliver: (StoryChoice?, StoryChoice?) -> Void = { [weak self] exact, city in
            self?.exactChoice = exact?.venue
            self?.cityChoice = city?.venue
            emit(["exact": exact?.record("exact") ?? .null, "city": city?.record("city") ?? .null])
        }
        guard let point else { deliver(nil, nil); return {} }
        let key = "\(point.latitude),\(point.longitude)"
        if let cached = resolvedChoices[key] { deliver(cached.exact, cached.city); return {} }
        let lookup = reverseGeocodeLocation(latitude: point.latitude, longitude: point.longitude) |> mapToSignal { place -> Signal<(StoryChoice?, StoryChoice?), NoError> in
            guard let place else { return .complete() }
            let exact = StoryChoice(point, place)
            guard let city = place.city, !city.isEmpty else { return .single((exact, nil)) }
            let query = [city, place.state, place.country].compactMap { $0 }.joined(separator: ", ")
            return .single((exact, nil)) |> then(geocodeLocation(address: query) |> map { center in
                guard let center, center.distance(to: point) < 1_000_000 else { return (exact, nil) }
                return (exact, StoryChoice(center, place, street: false))
            })
        }
        var lookups = 0, latest: (StoryChoice?, StoryChoice?) = (nil, nil)
        return ((.single((StoryChoice(point, nil), nil)) |> then(lookup)) |> deliverOnMainQueue).start(next: { value in
            lookups += 1
            latest = value
            deliver(value.0, value.1)
        }, completed: { [weak self] in if lookups > 1 { self?.resolvedChoices[key] = latest } }).dispose
    }

    func pickStoryVenue(_ event: String, _ location: LoomRecord?, _ id: String?, _ call: LoomCall) {
        let venue: MediaArea.Venue
        if let id {
            guard let found = venues[id] else { return }
            venue = found
        } else if let point = location.flatMap({ locationPoint(.record($0)) }) { venue = StoryChoice(point, nil).venue } else { return }
        let place = reverseGeocodeLocation(latitude: venue.latitude, longitude: venue.longitude) |> timeout(2, queue: .mainQueue(), alternate: .single(nil)) |> take(1) |> deliverOnMainQueue
        storyRequest.set(place.start(next: { [weak self] place in
            let result = MediaArea.Venue(latitude: venue.latitude, longitude: venue.longitude, venue: venue.venue, address: venue.address ?? address(place), queryId: venue.queryId, resultId: venue.resultId)
            self?.storyResult = (result, place?.countryCode)
            call.send(event, [.optionalString(venue.venue?.title), place.map(addressRecord) ?? .null])
        }))
    }
}
