import Localization
import CoreLocation
import SwiftSignalKit
import TelegramCore

struct StoryLocationChoice: Equatable {
    let title: String
    let subtitle: String
    let venue: MediaArea.Venue

    static func exact(_ location: CLLocation, placemark: ReverseGeocodedPlacemark? = nil) -> Self {
        let name = [placemark?.street, placemark?.city].compactMap { $0 }.joined(separator: ", ")
        let title = name.isEmpty ? placemark?.country ?? strings().storyLocationChoicesLocation : name
        let subtitle = placemark?.street == nil ? strings().storyLocationChoicesLocation : strings().storyLocationChoicesStreet
        let address = placemark.flatMap { placemark in
            placemark.countryCode.map { MapGeoAddress(country: $0, state: placemark.state, city: placemark.city, street: placemark.street) }
        }
        return Self(title: title, subtitle: subtitle,
                    venue: .init(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                        venue: nil, address: address, queryId: nil, resultId: nil))
    }

    static func city(_ coordinate: (Double, Double), near location: CLLocation, placemark: ReverseGeocodedPlacemark) -> Self? {
        let cityLocation = CLLocation(latitude: coordinate.0, longitude: coordinate.1)
        guard CLLocationCoordinate2DIsValid(cityLocation.coordinate), cityLocation.distance(from: location) < 1_000_000,
              let city = placemark.city, !city.isEmpty else { return nil }
        let title = [city, placemark.country].compactMap { $0 }.joined(separator: ", ")
        let address = placemark.countryCode.map { MapGeoAddress(country: $0, state: placemark.state, city: city, street: nil) }
        return Self(title: title, subtitle: strings().storyLocationChoicesCity,
                    venue: .init(latitude: cityLocation.coordinate.latitude, longitude: cityLocation.coordinate.longitude,
                        venue: nil, address: address, queryId: nil, resultId: nil))
    }
}

struct StoryLocationChoices: Equatable {
    var exact: StoryLocationChoice?
    var city: StoryLocationChoice?

    static func resolve(_ location: CLLocation?) -> Signal<Self, NoError> {
        guard let location, CLLocationCoordinate2DIsValid(location.coordinate) else { return .single(Self()) }
        let initial = Self(exact: .exact(location))
        let lookup = reverseGeocodeLocation(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
            |> mapToSignal { placemark -> Signal<Self, NoError> in
                guard let placemark else { return .complete() }
                let exact = Self(exact: .exact(location, placemark: placemark))
                guard let city = placemark.city, !city.isEmpty else { return .single(exact) }
                let query = [city, placemark.state, placemark.country].compactMap { $0 }.joined(separator: ", ")
                return .single(exact) |> then(geocodeLocation(address: query) |> map { center in
                    Self(exact: exact.exact, city: center.flatMap { StoryLocationChoice.city($0, near: location, placemark: placemark) })
                })
            }
        return .single(initial) |> then(lookup)
    }
}
