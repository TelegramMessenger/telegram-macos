import CoreLocation
import SwiftSignalKit

private func geocodeSignal<T>(
    _ run: @escaping (CLGeocoder, @escaping ([CLPlacemark]?, Error?) -> Void) -> Void, transform: @escaping (CLPlacemark) -> T?
) -> Signal<T?, NoError> {
    Signal { subscriber in
        let geocoder = CLGeocoder()
        run(geocoder) { placemarks, _ in
            subscriber.putNext(placemarks?.first.flatMap(transform))
            subscriber.putCompletion()
        }
        return ActionDisposable { geocoder.cancelGeocode() }
    }
}

func geocodeLocation(address: String) -> Signal<(Double, Double)?, NoError> {
    geocodeSignal({ $0.geocodeAddressString(address, completionHandler: $1) }) { $0.location.map { ($0.coordinate.latitude, $0.coordinate.longitude) } }
}

public struct ReverseGeocodedPlacemark: Equatable {
    public let street, city, country, countryCode, state: String?
    public var fullAddress: String { [street, city, country].compactMap { $0 }.joined(separator: ", ") }
}

public func reverseGeocodeLocation(latitude: Double, longitude: Double) -> Signal<ReverseGeocodedPlacemark?, NoError> {
    geocodeSignal({ $0.reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude), completionHandler: $1) }) {
        ReverseGeocodedPlacemark(street: $0.thoroughfare, city: $0.locality, country: $0.country, countryCode: $0.isoCountryCode, state: $0.administrativeArea)
    }
}
