import AppKit
import MapKit
import TelegramTheme

public final class LocationPinAnnotationView : MKAnnotationView {
    private let pinLayer = CALayer()

    public override var isFlipped: Bool { false }

    public override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)

        frame = CGRect(x: 0, y: 0, width: 60, height: 60)
        wantsLayer = true
        layer?.masksToBounds = false

        pinLayer.contents = TelegramThemeHooks.shared.darkAppearance().icons.locationMapPin
        pinLayer.frame = CGRect(x: 10, y: 30, width: 40, height: 46)
        pinLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        layer?.addSublayer(pinLayer)
    }

    public required convenience init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        pinLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    public static var reuseIdentifier: String {
        return "peer"
    }
}

public extension MKMapView {
    func focusVenue(at userLocation: CLLocationCoordinate2D) {
        var region = MKCoordinateRegion()
        var span = MKCoordinateSpan()
        span.latitudeDelta = CLLocationDegrees(0.005)
        span.longitudeDelta = CLLocationDegrees(0.005)
        var location = CLLocationCoordinate2D()
        location.latitude = userLocation.latitude
        location.longitude = userLocation.longitude
        region.span = span
        region.center = location
        setRegion(region, animated: false)
    }
}
