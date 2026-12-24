import MapKit
import PlatformServices

final class LocationPickerMap: NSObject, PlatformMapView, MKMapViewDelegate {
    private let map = MKMapView()
    private let maskLayer = CALayer()
    private var maskObservation: PlatformObservation?
    private var pinAnnotation: MKPointAnnotation?
    private var pinStyle: PlatformMapPin?
    private var isFocusing = false
    var onEvent: ((PlatformMapEvent) -> Void)?
    var host: PlatformHost { map }
    var showsUserLocation = false { didSet { map.showsUserLocation = showsUserLocation } }
    var showsZoomControls = false { didSet { map.showsZoomControls = showsZoomControls } }
    var showsBuildings = true { didSet { map.showsBuildings = showsBuildings } }
    var showsPitchControl = false {
        didSet { if #available(macOS 11.0, *) { map.showsPitchControl = showsPitchControl } }
    }
    var isDark = false { didSet { applyAppearance() } }
    var cornerRadius: CGFloat = 0 { didSet { updateMask() } }
    var accessibilityLabel: String {
        get { map.accessibilityLabel() ?? "" }
        set { map.setAccessibilityLabel(newValue) }
    }
    var style = PlatformMapStyle.standard {
        didSet { if style != oldValue { map.mapType = switch style { case .standard: .standard; case .satellite: .satellite; case .hybrid: .hybrid } } }
    }

    init(accessibilityLabel: String) {
        super.init()
        map.showsZoomControls = false; map.wantsLayer = true; map.delegate = self; map.setAccessibilityLabel(accessibilityLabel)
        maskLayer.backgroundColor = CGColor(gray: 0, alpha: 1)
    }
    deinit {
        maskObservation?.cancel()
        map.showsUserLocation = false
        map.delegate = nil
    }

    func focus(_ coordinate: PlatformCoordinate?, span: Double, animated: Bool) {
        let center = coordinate.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) } ?? map.userLocation.coordinate
        isFocusing = true
        map.setRegion(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)), animated: animated)
        isFocusing = false
    }
    func zoom(by factor: Double) {
        guard !map.bounds.isEmpty, let camera = map.camera.copy() as? MKMapCamera else { return }
        camera.altitude *= factor; map.setCamera(camera, animated: true)
    }
    func coordinate(at point: CGPoint) -> PlatformCoordinate? {
        let coordinate = map.convert(point, toCoordinateFrom: map)
        return PlatformCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
    func setPin(coordinate: PlatformCoordinate?, style: PlatformMapPin) {
        pinStyle = style
        guard let coordinate else {
            if let pinAnnotation { map.removeAnnotation(pinAnnotation); self.pinAnnotation = nil }
            return
        }
        let target = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
        if let existing = pinAnnotation {
            if existing.coordinate.latitude != target.latitude || existing.coordinate.longitude != target.longitude {
                existing.coordinate = target
            }
            (map.view(for: existing) as? MacMapPinView)?.apply(style)
        } else {
            let annotation = MKPointAnnotation()
            annotation.coordinate = target
            pinAnnotation = annotation
            map.addAnnotation(annotation)
        }
    }

    private func applyAppearance() {
        let name: NSAppearance.Name
        if #available(macOS 10.14, *) { name = isDark ? .darkAqua : .aqua } else { name = isDark ? .vibrantDark : .aqua }
        if map.appearance?.name != name { map.appearance = NSAppearance(named: name) }
    }

    private func updateMask() {
        if cornerRadius > 0 {
            if maskObservation == nil {
                maskObservation = map.observeLayout { [weak self] in self?.updateMask() }
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            maskLayer.frame = map.bounds
            maskLayer.cornerRadius = cornerRadius
            if #available(macOS 10.15, *) { maskLayer.cornerCurve = .continuous }
            CATransaction.commit()
            if map.layer?.mask !== maskLayer { map.layer?.mask = maskLayer }
        } else {
            maskObservation?.cancel()
            maskObservation = nil
            if map.layer?.mask === maskLayer { map.layer?.mask = nil }
        }
    }

    func handleRegionWillChange(event: NSEvent?) {
        onEvent?(.regionWillChange)
        if !isFocusing, isUserDragEvent(event) {
            onEvent?(.userDragged)
        }
    }

    private func isUserDragEvent(_ event: NSEvent?) -> Bool {
        guard let event, event.window === map.window,
              map.bounds.contains(map.convert(event.locationInWindow, from: nil)) else { return false }
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDragged, .scrollWheel, .magnify, .rotate, .gesture, .swipe: return true
        default: return false
        }
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard annotation === pinAnnotation, let pinStyle else { return nil }
        let view = (mapView.dequeueReusableAnnotationView(withIdentifier: MacMapPinView.reuseIdentifier) as? MacMapPinView)
            ?? MacMapPinView(annotation: annotation, reuseIdentifier: MacMapPinView.reuseIdentifier)
        view.annotation = annotation
        view.onActivate = { [weak self] in self?.onEvent?(.pinActivated) }
        view.apply(pinStyle)
        return view
    }
    func mapView(_: MKMapView, didUpdate userLocation: MKUserLocation) { userLocation.location.flatMap(PlatformLocationFix.init).map { onEvent?(.userLocation($0)) } }
    func mapView(_: MKMapView, regionWillChangeAnimated _: Bool) { handleRegionWillChange(event: NSApp?.currentEvent) }
    func mapView(_: MKMapView, regionDidChangeAnimated _: Bool) { onEvent?(.regionDidChange) }
    func mapView(_: MKMapView, didFailToLocateUserWithError error: Error) { if (error as? CLError)?.code == .denied { onEvent?(.locationDenied) } }
}

final class MacMapPinView: MKAnnotationView {
    static let reuseIdentifier = "mac-map-pin"
    private let pinLayer = CALayer()
    private var avatarLayer: CALayer?
    private var pinAccessibilityLabel: String?
    private var pressed = false
    var onActivate: (() -> Void)?
    override var isFlipped: Bool { false }

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 60, height: 60)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(pinLayer)
    }

    required convenience init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(_ style: PlatformMapPin) {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        switch style {
        case let .standard(image, label):
            pinAccessibilityLabel = label
            avatarLayer?.removeFromSuperlayer()
            avatarLayer = nil
            pinLayer.cornerRadius = 0
            pinLayer.backgroundColor = nil
            pinLayer.shadowOpacity = 0
            pinLayer.shadowPath = nil
            pinLayer.contents = image
            pinLayer.frame = CGRect(x: 10, y: 30, width: 40, height: 46)
            pinLayer.contentsScale = scale
        case let .liveAvatar(image, label):
            pinAccessibilityLabel = label
            pinLayer.contents = nil
            pinLayer.frame = CGRect(x: 9, y: 9, width: 42, height: 42)
            pinLayer.cornerRadius = 21
            if #available(macOS 10.15, *) { pinLayer.cornerCurve = .continuous }
            pinLayer.backgroundColor = CGColor(gray: 1, alpha: 1)
            pinLayer.shadowColor = CGColor(gray: 0, alpha: 1)
            pinLayer.shadowOpacity = 0.3
            pinLayer.shadowRadius = 2.5
            pinLayer.shadowOffset = .zero
            pinLayer.shadowPath = CGPath(ellipseIn: pinLayer.bounds, transform: nil)
            if avatarLayer == nil {
                let avatar = CALayer()
                avatar.frame = CGRect(x: 10, y: 10, width: 40, height: 40)
                layer?.addSublayer(avatar)
                avatarLayer = avatar
            }
            avatarLayer?.contentsScale = scale
            avatarLayer?.contents = image
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        if let avatarLayer { avatarLayer.contentsScale = scale } else { pinLayer.contentsScale = scale }
    }

    override func mouseDown(with event: NSEvent) {
        guard onActivate != nil, pinAccessibilityLabel != nil else { super.mouseDown(with: event); return }
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let onActivate, pinAccessibilityLabel != nil else { super.mouseUp(with: event); return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        guard pressed else { return }
        pressed = false
        if inside { onActivate() }
    }

    override func isAccessibilityElement() -> Bool { pinAccessibilityLabel != nil ? true : super.isAccessibilityElement() }
    override func accessibilityRole() -> NSAccessibility.Role? { pinAccessibilityLabel != nil ? .button : super.accessibilityRole() }
    override func accessibilityLabel() -> String? { pinAccessibilityLabel ?? super.accessibilityLabel() }

    override func accessibilityPerformPress() -> Bool {
        guard let onActivate, pinAccessibilityLabel != nil else { return super.accessibilityPerformPress() }
        onActivate()
        return true
    }
}
