import PlatformServices
import SwiftSignalKit

private func geocodingSignal<T>(_ start: @escaping (@escaping (T?) -> Void) -> PlatformObservation) -> Signal<T?, NoError> {
    Signal { subscriber in
        let request = start { result in
            subscriber.putNext(result)
            subscriber.putCompletion()
        }
        return ActionDisposable { request.cancel() }
    }
}

public func geocodeLocation(address: String) -> Signal<PlatformCoordinate?, NoError> {
    geocodingSignal { Platform.current.geocoder.coordinate(of: address, completion: $0) }
}

public extension PlatformPlace {
    var fullAddress: String { [street, city, country].compactMap { $0 }.joined(separator: ", ") }
}

public func reverseGeocodeLocation(latitude: Double, longitude: Double) -> Signal<PlatformPlace?, NoError> {
    guard let coordinate = PlatformCoordinate(latitude: latitude, longitude: longitude) else { return .single(nil) }
    return geocodingSignal { Platform.current.geocoder.place(at: coordinate, completion: $0) }
}
