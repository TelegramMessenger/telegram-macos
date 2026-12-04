import AppKit
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import MapKit
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum LocationModalPreviewLoomLibrary {
    static func geocode(address: String) -> Signal<MediaArea.Venue?, NoError> {
        geocodeLocation(address: address) |> deliverOnMainQueue |> map { coordinates in
            coordinates.map { latitude, longitude in
                MediaArea.Venue(latitude: latitude, longitude: longitude, venue: MapVenue(title: address, address: nil, provider: nil, id: nil, type: nil), address: nil, queryId: nil, resultId: nil)
            }
        }
    }

    static func make(context _: any AccountContextProtocol, venue: MediaArea.Venue, tracksUserLocation: Bool = true) -> (state: [String: Value], libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.locationPreview])
        libraries.implement("locationPreview.distance") { args in
            guard args.count == 2, let venue = location(args[0]), let userLocation = location(args[1]) else { return .string("") }
            return .string(stringForDistance(distance: venue.distance(from: userLocation)))
        }
        let coordinate = CLLocationCoordinate2D(latitude: venue.latitude, longitude: venue.longitude)
        let media: LoomNativeControlFactory = { element, changed in
            guard element.style.image.hasPrefix(LocationPreviewMap.prefix) else { return nil }
            return LocationPreviewMap(coordinate: coordinate, tracksUserLocation: tracksUserLocation, changed: changed)
        }
        let state: [String: Value] = [
            "venue": .record([
                "latitude": .double(venue.latitude),
                "longitude": .double(venue.longitude),
                "coordinateText": .string("\(venue.latitude), \(venue.longitude)"),
                "title": venue.venue.map { .string($0.title) } ?? .null,
                "address": venue.venue?.address.map { .string($0) } ?? .null,
            ]),
        ]
        return (state, libraries, media)
    }

    static func record(_ coordinate: CLLocationCoordinate2D) -> Value {
        .record(["latitude": .double(coordinate.latitude), "longitude": .double(coordinate.longitude)])
    }

    private static func location(_ value: Value) -> CLLocation? {
        guard case let .record(fields) = value,
              let latitude = fields["latitude"]?.asDouble,
              let longitude = fields["longitude"]?.asDouble,
              CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)) else { return nil }
        return CLLocation(latitude: latitude, longitude: longitude)
    }
}

private final class LocationPreviewMap: NSView, LoomNativeControl, MKMapViewDelegate {
    static let prefix = "venue-preview:"

    private let map = MKMapView()
    private let coordinate: CLLocationCoordinate2D
    private let changed: (Value) -> Void
    private var pendingFocus: (target: Substring, animated: Bool)? = ("overview", false)
    private var focusRequest: Substring = "overview:0"

    var view: NSView { self }

    init(coordinate: CLLocationCoordinate2D, tracksUserLocation: Bool, changed: @escaping (Value) -> Void) {
        self.coordinate = coordinate
        self.changed = changed
        super.init(frame: .zero)
        addSubview(map)
        map.delegate = self
        map.showsZoomControls = true
        map.showsUserLocation = tracksUserLocation
        map.showsBuildings = true
        let pin = MKPointAnnotation()
        pin.coordinate = coordinate
        map.addAnnotation(pin)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        map.delegate = nil
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let appearanceName: NSAppearance.Name
        if #available(macOS 10.14, *) {
            appearanceName = theme.isDark ? .darkAqua : .aqua
        } else {
            appearanceName = theme.isDark ? .vibrantDark : .aqua
        }
        if map.appearance?.name != appearanceName {
            map.appearance = NSAppearance(named: appearanceName)
        }
        let request = element.style.image.dropFirst(Self.prefix.count)
        if request != focusRequest, let target = request.split(separator: ":").first {
            focusRequest = request
            pendingFocus = (target, animated)
            applyFocus()
        }
    }

    override func layout() {
        super.layout()
        map.frame = bounds
        applyFocus()
    }

    private func applyFocus() {
        guard let focus = pendingFocus, !map.bounds.isEmpty else { return }
        pendingFocus = nil
        let center: CLLocationCoordinate2D
        if focus.target == "user" {
            guard let location = map.userLocation.location else { return }
            center = location.coordinate
        } else {
            center = coordinate
        }
        let delta = focus.target == "overview" ? 0.05 : 0.005
        map.setRegion(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: delta, longitudeDelta: delta)), animated: focus.animated)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard annotation is MKPointAnnotation else { return nil }
        return LocationPreviewPinView(annotation: annotation) { [weak self] in
            self?.changed(.string("pin"))
        }
    }

    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        guard let coordinate = userLocation.location?.coordinate, CLLocationCoordinate2DIsValid(coordinate) else { return }
        changed(LocationModalPreviewLoomLibrary.record(coordinate))
    }
}

private final class LocationPreviewPinView: MKAnnotationView {
    private let activate: () -> Void
    private let pinLayer = CALayer()
    private var pressed = false

    override var isFlipped: Bool { false }

    init(annotation: MKAnnotation, activate: @escaping () -> Void) {
        self.activate = activate
        super.init(annotation: annotation, reuseIdentifier: nil)
        frame.size = NSSize(width: 60, height: 60)
        wantsLayer = true
        layer?.masksToBounds = false

        pinLayer.contents = TelegramThemeHooks.shared.darkAppearance().icons.locationMapPin
        pinLayer.frame = CGRect(x: 10, y: 30, width: 40, height: 46)
        pinLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        layer?.addSublayer(pinLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        pinLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        guard pressed else { return }
        pressed = false
        if inside {
            activate()
        }
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        L.voiceOver.commonLocation
    }

    override func accessibilityPerformPress() -> Bool {
        activate()
        return true
    }
}
