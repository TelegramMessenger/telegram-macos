import MapKit

public final class MacMapEvents: NSObject, MKMapViewDelegate {
    public var annotationView: ((MKMapView, MKAnnotation) -> MKAnnotationView?)?
    public var userMoved: ((CLLocation) -> Void)?
    public var userFailed: ((Error) -> Void)?
    public var regionWillChange: (() -> Void)?
    public var regionDidChange: (() -> Void)?

    public func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? { annotationView?(mapView, annotation) }
    public func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) { userLocation.location.map { userMoved?($0) } }
    public func mapView(_ mapView: MKMapView, didFailToLocateUserWithError error: Error) { userFailed?(error) }
    public func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) { regionWillChange?() }
    public func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) { regionDidChange?() }
}

public final class MacMapPin: NSObject, MKAnnotation {
    public let coordinate: CLLocationCoordinate2D
    public let content: Any

    public init(_ coordinate: CLLocationCoordinate2D, content: Any) {
        (self.coordinate, self.content) = (coordinate, content)
    }
}
