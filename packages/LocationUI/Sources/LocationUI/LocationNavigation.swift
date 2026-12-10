import FeatureNavigation
import InputDataUI
import MapKit
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

public enum LocationNavigation {
    public static func requestLocation() -> Signal<UserLocationRequestResult, NoError> {
        return navigationResults(from: requestUserLocation())
    }

    static func navigationResults(from request: Signal<UserLocationResult, UserLocationError>) -> Signal<UserLocationRequestResult, NoError> {
        return request |> map { result -> UserLocationRequestResult in
            switch result {
            case let .success(location):
                return .success(location)
            }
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
        let picker = BusinessLocationPickerAdapter(context: context)
        picker.onPick = { coordinate, _ in
            onPick(coordinate)
        }
        guard let modal = LocationModalController(picker, destination: .business(current)) else { return }
        showModal(with: modal, for: context.window)
    }

    public static func reverseGeocodeAddress(latitude: Double, longitude: Double) -> Signal<String?, NoError> {
        return reverseGeocodeLocation(latitude: latitude, longitude: longitude) |> map { $0?.fullAddress }
    }

    public static func configureMapView(_ mapView: MKMapView, coordinate: CLLocationCoordinate2D) {
        mapView.register(LocationPinAnnotationView.self, forAnnotationViewWithReuseIdentifier: LocationPinAnnotationView.reuseIdentifier)
        mapView.focusVenue(at: coordinate)
    }

    public static func dequeueMapPinView(_ mapView: MKMapView, annotation: MKAnnotation) -> MKAnnotationView? {
        return mapView.dequeueReusableAnnotationView(withIdentifier: LocationPinAnnotationView.reuseIdentifier, for: annotation)
    }
}

private final class BusinessLocationPickerAdapter: LocationChatInteraction {
    let locationContext: (any AccountContextProtocol)
    var onPick: ((CLLocationCoordinate2D, MapVenue?) -> Void)?

    init(context: any AccountContextProtocol) {
        self.locationContext = context
    }

    var locationPeerId: PeerId {
        return locationContext.peerId
    }

    func sendPickedLocation(_ coordinate: CLLocationCoordinate2D, _ venue: MapVenue?) {
        onPick?(coordinate, venue)
    }
}
