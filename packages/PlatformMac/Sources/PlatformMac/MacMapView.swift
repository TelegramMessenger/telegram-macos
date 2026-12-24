import MapKit
import PlatformServices

class LocationPickerMap: NSObject, PlatformMapView, MKMapViewDelegate {
    let map = MKMapView()
    var onEvent: ((PlatformMapEvent) -> Void)?
    var host: PlatformHost { map }
    var showsUserLocation = false { didSet { map.showsUserLocation = showsUserLocation } }
    var style = PlatformMapStyle.standard {
        didSet { if style != oldValue { map.mapType = switch style { case .standard: .standard; case .satellite: .satellite; case .hybrid: .hybrid } } }
    }

    init(accessibilityLabel: String?) {
        super.init()
        map.showsZoomControls = false; map.wantsLayer = true; map.delegate = self; accessibilityLabel.map(map.setAccessibilityLabel)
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

public final class LocationPinAnnotationView: MKAnnotationView {
    static let avatarIdentifier = "live-location-peer"
    public static var reuseIdentifier: String { "peer" }
    private let pinLayer = MacStillLayer.make()
    private var avatarLayer: CALayer?
    private var avatarRequest: PlatformObservation?
    private var pin: PlatformMapPin? { (annotation as? MacMapPin)?.pin }
    public override var annotation: MKAnnotation? { didSet { updateArtwork() } }
    private var pressed = false
    public override var isFlipped: Bool { false }

    public override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 60, height: 60)
        wantsLayer = true
        layer?.masksToBounds = false
        let scale = window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2
        if reuseIdentifier == Self.avatarIdentifier {
            pinLayer.frame = CGRect(x: 9, y: 9, width: 42, height: 42)
            pinLayer.cornerRadius = 21
            if #available(macOS 10.15, *) { pinLayer.cornerCurve = .continuous }
            pinLayer.backgroundColor = CGColor(gray: 1, alpha: 1)
            pinLayer.shadowColor = CGColor(gray: 0, alpha: 1)
            pinLayer.shadowOpacity = 0.3
            pinLayer.shadowRadius = 2.5
            pinLayer.shadowOffset = .zero
            pinLayer.shadowPath = CGPath(ellipseIn: pinLayer.bounds, transform: nil)
            let avatar = MacStillLayer.make()
            (avatar.frame, avatar.contentsScale) = (CGRect(x: 10, y: 10, width: 40, height: 40), scale)
            avatarLayer = avatar
        } else {
            pinLayer.frame = CGRect(x: 10, y: 30, width: 40, height: 46)
            pinLayer.contentsScale = scale
        }
        layer?.addSublayer(pinLayer)
        if let avatarLayer { layer?.addSublayer(avatarLayer) }
        updateArtwork()
    }

    public required convenience init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateArtwork() {
        if avatarLayer == nil, case let .icon(image)? = pin?.artwork { pinLayer.contents = image.cgImage }
        guard let avatarLayer, case let .avatar(load?)? = pin?.artwork else { return }
        let scale = window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2
        avatarLayer.contentsScale = scale
        avatarRequest = load(scale) { [weak avatarLayer] in avatarLayer?.contents = $0?.cgImage }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if avatarLayer != nil { updateArtwork() }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if avatarLayer != nil { updateArtwork() } else { pinLayer.contentsScale = window?.backingScaleFactor ?? 2 }
    }

    public override func mouseDown(with event: NSEvent) {
        guard pin?.press != nil else { super.mouseDown(with: event); return }
        pressed = true
    }

    public override func mouseUp(with event: NSEvent) {
        guard let press = pin?.press else { super.mouseUp(with: event); return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        guard pressed else { return }
        pressed = false
        if inside { press() }
    }

    public override func isAccessibilityElement() -> Bool { pin?.press != nil ? true : super.isAccessibilityElement() }
    public override func accessibilityRole() -> NSAccessibility.Role? { pin?.press != nil ? .button : super.accessibilityRole() }
    public override func accessibilityLabel() -> String? { pin?.press != nil ? pin?.accessibilityLabel : super.accessibilityLabel() }

    public override func accessibilityPerformPress() -> Bool {
        guard let press = pin?.press else { return super.accessibilityPerformPress() }
        press()
        return true
    }
}

public final class MacMapPin: NSObject, MKAnnotation {
    public let coordinate: CLLocationCoordinate2D
    let pin: PlatformMapPin

    public init(_ pin: PlatformMapPin, at coordinate: PlatformCoordinate) {
        (self.pin, self.coordinate) = (pin, CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }
}

final class LocationPreviewMap: LocationPickerMap, PlatformPreviewMap {
    private var pin: MacMapPin?

    init(showsPitchControl: Bool) {
        super.init(accessibilityLabel: nil)
        (map.showsZoomControls, map.showsBuildings, showsUserLocation) = (true, true, true)
        for identifier in [LocationPinAnnotationView.reuseIdentifier, LocationPinAnnotationView.avatarIdentifier] {
            map.register(LocationPinAnnotationView.self, forAnnotationViewWithReuseIdentifier: identifier)
        }
        if #available(macOS 11.0, *), showsPitchControl { map.showsPitchControl = true }
    }

    var movesUnderPointer: Bool {
        guard let event = Platform.current.input.nativeEvent, event.window === map.window, map.bounds.contains(map.convert(event.locationInWindow, from: nil)) else { return false }
        return [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDragged, .scrollWheel, .magnify, .rotate, .gesture, .swipe].contains(event.type)
    }
    func setAccessibilityLabel(_ label: String) { map.setAccessibilityLabel(label) }
    func setAppearance(isDark: Bool) {
        let name: NSAppearance.Name
        if #available(macOS 10.14, *) { name = isDark ? .darkAqua : .aqua } else { name = isDark ? .vibrantDark : .aqua }
        if map.appearance?.name != name { map.appearance = NSAppearance(named: name) }
    }
    func roundCorners(_ radius: CGFloat) {
        let mask = map.layer?.mask as? CAShapeLayer ?? CAShapeLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (mask.frame, mask.path) = (map.bounds, CGPath(roundedRect: map.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        map.layer?.mask = mask
        CATransaction.commit()
    }
    func setPin(_ pin: PlatformMapPin, at coordinate: PlatformCoordinate) {
        self.pin.map(map.removeAnnotation)
        let pin = MacMapPin(pin, at: coordinate)
        self.pin = pin
        map.addAnnotation(pin)
    }
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard let pin = annotation as? MacMapPin else { return nil }
        let identifier: String
        switch pin.pin.artwork { case .icon: identifier = LocationPinAnnotationView.reuseIdentifier; case .avatar: identifier = LocationPinAnnotationView.avatarIdentifier }
        return mapView.dequeueReusableAnnotationView(withIdentifier: identifier, for: pin)
    }
}
