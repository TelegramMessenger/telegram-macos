import FeatureNavigation
import InputDataUI; import LoomUI
import MapKit
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum LocationNavigation {
    public static func requestLocation() -> Signal<UserLocationRequestResult, NoError> { navigationResults(from: requestUserLocation()) }
    static func navigationResults(from request: Signal<UserLocationResult, UserLocationError>) -> Signal<UserLocationRequestResult, NoError> {
        request |> map { result -> UserLocationRequestResult in
            switch result { case let .success(location): return .success(location) }
        } |> `catch` { error -> Signal<UserLocationRequestResult, NoError> in
            switch error {
            case .restricted: return .single(.restricted)
            case .notDetermined: return .single(.notDetermined)
            case .denied: return .single(.denied)
            case .wifiRequired: return .single(.wifiRequired)
            case .disabled: return .single(.disabled)
            }
        }
    }

    public static func showBusinessPicker(context: any AccountContextProtocol, current: CLLocationCoordinate2D?, onPick: @escaping (CLLocationCoordinate2D) -> Void) {
        let select: (TelegramMediaMap) -> Void = { onPick(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
        LoomScreens.present("location.picker", context: context, native: ["destination": SelectLocationDestination.business(current), "select": select])
    }

    public static func reverseGeocodeAddress(latitude: Double, longitude: Double) -> Signal<String?, NoError> {
        return reverseGeocodeLocation(latitude: latitude, longitude: longitude) |> map { $0?.fullAddress }
    }
    public static func preview(_ context: any AccountContextProtocol, address: String) -> Signal<ModalPresentable?, NoError> {
        geocodeLocation(address: address) |> deliverOnMainQueue |> map { coordinates in
            guard let coordinates else { return nil }
            let latitude = coordinates.latitude, longitude = coordinates.longitude
            let venue: Value = ["latitude": .double(latitude), "longitude": .double(longitude), "title": .string(address), "address": .null]
            let media: LoomNativeControlFactory = { element, changed in
                element.style.image.hasPrefix("venue-preview:") ? LocationMapView(pin: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), changed: changed) : nil
            }
            return LoomScreens.modal("location.preview", context: context, state: ["venue": venue], native: ["media": media])
        }
    }
}
