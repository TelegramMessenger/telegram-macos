import Cocoa
import MapKit
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

public struct BusinessLocationHooks {
    public var showLocationPicker: (any AccountContextProtocol, CLLocationCoordinate2D?, @escaping (CLLocationCoordinate2D) -> Void) -> Void
    public var reverseGeocodeAddress: (Double, Double) -> Signal<String?, NoError>
    public var configureMapView: (MKMapView, CLLocationCoordinate2D) -> Void
    public var dequeueMapPinView: (MKMapView, MKAnnotation) -> MKAnnotationView?

    public init(
        showLocationPicker: @escaping (any AccountContextProtocol, CLLocationCoordinate2D?, @escaping (CLLocationCoordinate2D) -> Void) -> Void = { _, _, _ in },
        reverseGeocodeAddress: @escaping (Double, Double) -> Signal<String?, NoError> = { _, _ in .single(nil) },
        configureMapView: @escaping (MKMapView, CLLocationCoordinate2D) -> Void = { _, _ in },
        dequeueMapPinView: @escaping (MKMapView, MKAnnotation) -> MKAnnotationView? = { _, _ in nil }
    ) {
        self.showLocationPicker = showLocationPicker
        self.reverseGeocodeAddress = reverseGeocodeAddress
        self.configureMapView = configureMapView
        self.dequeueMapPinView = dequeueMapPinView
    }

    private static var installed: BusinessLocationHooks?

    public static var shared: BusinessLocationHooks {
        installed ?? BusinessLocationHooks()
    }

    public static func install(_ hooks: BusinessLocationHooks) {
        installed = hooks
    }
}

public enum BusinessLocationLoom {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("business.location") { _, call, update in
            if case let .record(current) = call.current, current["ready"]?.isTruthy == true { return {} }
            guard let context = account(call) else { return {} }
            let disposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessLocation(id: context.peerId)) |> deliverOnMainQueue).start(next: { location in
                let saved = record(location?.address, location?.coordinates.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                update(.record([
                    "ready": .bool(true),
                    "lat": location?.coordinates.map { .double($0.latitude) } ?? .null,
                    "lon": location?.coordinates.map { .double($0.longitude) } ?? .null,
                    "saved": saved,
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("business.address") { _, call, update in
            if !call.current.text.isEmpty { return {} }
            guard let context = account(call) else { return {} }
            let disposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessLocation(id: context.peerId)) |> deliverOnMainQueue).start(next: { location in
                update(.string(location?.address ?? ""))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("business.pickLocation") { args, call in
            guard args.count == 3, let context = account(call) else { return }
            let event = args[0].text
            let current = coordinate(args[1], args[2])
            BusinessLocationHooks.shared.showLocationPicker(context, current) { coordinate in
                call.send(event, [.double(coordinate.latitude), .double(coordinate.longitude)])
            }
        }
        libraries.implementAction("business.geocode") { args, call in
            guard args.count == 3, let lat = args[1].asDouble, let lon = args[2].asDouble else { return }
            let event = args[0].text
            _ = (BusinessLocationHooks.shared.reverseGeocodeAddress(lat, lon) |> deliverOnMainQueue).startStandalone(next: { value in
                call.send(event, [.string(value ?? "")])
            })
        }
        libraries.implementAsync("business.geocode") { args, call in
            guard args.count == 2, let lat = args[0].asDouble, let lon = args[1].asDouble else {
                call.reply(.string(""))
                return
            }
            let disposable = (BusinessLocationHooks.shared.reverseGeocodeAddress(lat, lon) |> deliverOnMainQueue).startStandalone(next: { value in
                call.reply(.string(value ?? ""))
            })
            call.onCancel { disposable.dispose() }
        }
        libraries.implementAction("business.saveLocation") { args, call in
            guard args.count == 3, let context = account(call) else { return }
            let address = args[0].text
            let location: TelegramBusinessLocation? = address.isEmpty ? nil : .init(address: address, coordinates: coordinate(args[1], args[2]).map { .init(latitude: $0.latitude, longitude: $0.longitude) })
            _ = context.engine.accountData.updateAccountBusinessLocation(businessLocation: location).start()
        }
    }

    public static func media(fallback: LoomNativeControlFactory?) -> LoomNativeControlFactory {
        return { element, changed in
            let source = element.style.image
            guard source.hasPrefix("map:") else { return fallback?(element, changed) }
            let parts = source.dropFirst("map:".count).split(separator: ",").compactMap { Double($0) }
            guard parts.count == 2 else { return nil }
            return BusinessMapControl(CLLocationCoordinate2D(latitude: parts[0], longitude: parts[1]))
        }
    }

    public static func record(_ address: String?, _ coordinate: CLLocationCoordinate2D?) -> Value {
        guard let address, !address.isEmpty else { return .null }
        return .record([
            "address": .string(address),
            "lat": coordinate.map { .double($0.latitude) } ?? .null,
            "lon": coordinate.map { .double($0.longitude) } ?? .null,
        ])
    }

    private static func coordinate(_ lat: Value, _ lon: Value) -> CLLocationCoordinate2D? {
        guard let lat = lat.asDouble, let lon = lon.asDouble else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    private static func account(_ call: LoomCall) -> (any AccountContextProtocol)? {
        guard let view = call.origin as? NSView else { return nil }
        return LoomScreenController.owner(of: view)?.account as? any AccountContextProtocol
    }
}

private final class BusinessMapPin: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    init(_ coordinate: CLLocationCoordinate2D) {
        self.coordinate = coordinate
    }
}

private final class BusinessMapControl: LoomNativeControl {
    private let container: BusinessMapView
    var view: NSView { container }

    init(_ coordinate: CLLocationCoordinate2D) {
        container = BusinessMapView(coordinate)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        container.radius = element.style.cornerRadius
    }
}

private final class BusinessMapView: View, MKMapViewDelegate {
    private let mapView = MKMapView()
    private let shape = CAShapeLayer()
    var radius: CGFloat = 0 {
        didSet { if radius != oldValue { needsLayout = true } }
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        super.init(frame: .zero)
        addSubview(mapView)
        BusinessLocationHooks.shared.configureMapView(mapView, coordinate)
        mapView.delegate = self
        mapView.showsZoomControls = false
        mapView.showsUserLocation = false
        mapView.isZoomEnabled = false
        mapView.isScrollEnabled = false
        mapView.showsBuildings = false
        mapView.appearance = theme.appearance
        mapView.addAnnotation(BusinessMapPin(coordinate))
        shape.disableActions()
        layer?.mask = shape
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        mapView.delegate = nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard annotation is BusinessMapPin else { return nil }
        return BusinessLocationHooks.shared.dequeueMapPinView(mapView, annotation)
    }

    override func layout() {
        super.layout()
        mapView.frame = bounds
        shape.frame = bounds
        let path = CGMutablePath()
        let maxx = bounds.width, maxy = bounds.height, midx = maxx / 2, midy = maxy / 2
        path.move(to: NSMakePoint(0, midy))
        path.addArc(tangent1End: NSMakePoint(0, 0), tangent2End: NSMakePoint(midx, 0), radius: 0)
        path.addArc(tangent1End: NSMakePoint(maxx, 0), tangent2End: NSMakePoint(maxx, midy), radius: 0)
        path.addArc(tangent1End: NSMakePoint(maxx, maxy), tangent2End: NSMakePoint(midx, maxy), radius: radius)
        path.addArc(tangent1End: NSMakePoint(0, maxy), tangent2End: NSMakePoint(0, midy), radius: radius)
        shape.path = path
    }
}
