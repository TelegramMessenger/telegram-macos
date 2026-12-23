import MapKit
import PlatformServices

final class LocationPickerMap: NSObject, PlatformMapView, MKMapViewDelegate {
    private let map = MKMapView()
    var onEvent: ((PlatformMapEvent) -> Void)?
    var host: PlatformHost { map }
    var showsUserLocation = false { didSet { map.showsUserLocation = showsUserLocation } }
    var style = PlatformMapStyle.standard {
        didSet { if style != oldValue { map.mapType = switch style { case .standard: .standard; case .satellite: .satellite; case .hybrid: .hybrid } } }
    }

    init(accessibilityLabel: String) {
        super.init()
        map.showsZoomControls = false; map.wantsLayer = true; map.delegate = self; map.setAccessibilityLabel(accessibilityLabel)
    }
    deinit { map.showsUserLocation = false; map.delegate = nil }

    func focus(_ coordinate: PlatformCoordinate?, span: Double, animated: Bool) {
        let center = coordinate.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) } ?? map.userLocation.coordinate
        map.setRegion(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)), animated: animated)
    }
    func zoom(by factor: Double) {
        guard !map.bounds.isEmpty, let camera = map.camera.copy() as? MKMapCamera else { return }
        camera.altitude *= factor; map.setCamera(camera, animated: true)
    }
    func coordinate(at point: CGPoint) -> PlatformCoordinate? {
        let coordinate = map.convert(point, toCoordinateFrom: map)
        return PlatformCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    func mapView(_: MKMapView, didUpdate userLocation: MKUserLocation) { userLocation.location.flatMap(PlatformLocationFix.init).map { onEvent?(.userLocation($0)) } }
    func mapView(_: MKMapView, regionWillChangeAnimated _: Bool) { onEvent?(.regionWillChange) }
    func mapView(_: MKMapView, regionDidChangeAnimated _: Bool) { onEvent?(.regionDidChange) }
    func mapView(_: MKMapView, didFailToLocateUserWithError error: Error) { if (error as? CLError)?.code == .denied { onEvent?(.locationDenied) } }
}
