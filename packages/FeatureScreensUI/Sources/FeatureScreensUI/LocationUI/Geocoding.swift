import PlatformServices
import SwiftSignalKit

func geocodingSignal<T>(_ start: @escaping (@escaping (T?) -> Void) -> PlatformObservation) -> Signal<T?, NoError> {
    Signal { subscriber in
        let request = start { result in
            subscriber.putNext(result)
            subscriber.putCompletion()
        }
        return ActionDisposable { request.cancel() }
    }
}

func geocodeLocation(address: String) -> Signal<PlatformCoordinate?, NoError> {
    geocodingSignal { Platform.current.geocoder.coordinate(of: address, completion: $0) }
}

public typealias ReverseGeocodedPlacemark = PlatformPlace

public extension PlatformPlace {
    var fullAddress: String { [street, city, country].compactMap { $0 }.joined(separator: ", ") }
}

public func reverseGeocodeLocation(latitude: Double, longitude: Double) -> Signal<ReverseGeocodedPlacemark?, NoError> {
    guard let coordinate = PlatformCoordinate(latitude: latitude, longitude: longitude) else { return .single(nil) }
    return geocodingSignal { Platform.current.geocoder.place(at: coordinate, completion: $0) }
}
