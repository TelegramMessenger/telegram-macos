import AppAnalytics
import InputDataUI
import LoomCore
import LoomAppKit; import FoundationUtils
import LoomTelegramAPI
import LoomUI
import MapKit
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum SelectLocationDestination: Equatable {
    case chat, select, business(CLLocationCoordinate2D?), story(CLLocationCoordinate2D?)
    var isStory: Bool { if case .story = self { true } else { false } }
    var loomName: String {
        switch self { case .chat: return "chat"; case .business: return "business"; case .select: return "select"; case .story: return "story" }
    }
}

private func mapVenue(_ v: LoomLocationVenue) -> MapVenue? {
    v.title.map { MapVenue(title: $0, address: v.address, provider: v.provider, id: v.venueId, type: v.type) }
}

private func storyArea(_ v: LoomLocationVenue) -> MediaArea.Venue {
    let address = v.country.map { MapGeoAddress(country: $0, state: v.state, city: v.city, street: v.street) }
    return MediaArea.Venue(latitude: v.latitude, longitude: v.longitude, venue: mapVenue(v), address: address, queryId: v.queryId, resultId: v.resultId)
}

private final class LocationPickerHost: LoomLocationPickerHost {
    let locationPeerId: Int64, locationIsStory: Bool
    private let confirm: (@escaping () -> Void) -> Void
    private(set) var venues: [String: LoomLocationVenue] = [:], exactChoice: LoomLocationVenue?, cityChoice: LoomLocationVenue?
    private(set) var storyResult: (venue: LoomLocationVenue, country: String?)?
    weak var mapView: LocationPickerMap?
    private var pendingFocus: ((LocationPickerMap) -> Void)?

    init(peerId: Int64, isStory: Bool, confirm: @escaping (@escaping () -> Void) -> Void) {
        (self.locationPeerId, self.locationIsStory, self.confirm) = (peerId, isStory, confirm)
    }
    func locationFocus(latitude: Double?, longitude: Double?, span: Double, animated: Bool) {
        let coord = latitude.flatMap { lat in longitude.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } }
        if let mapView, mapView.isLaidOut { mapView.focus(coord, span: span, animated: animated) } else { pendingFocus = { $0.focus(coord, span: span, animated: animated) } }
    }
    func mapDidLayout(_ map: LocationPickerMap) { guard let apply = pendingFocus else { return }; pendingFocus = nil; apply(map) }
    func locationZoom(factor: Double) { mapView?.zoom(factor) }
    func locationConfirmSend(_ invoke: @escaping () -> Void) { confirm(invoke) }
    func locationMergeVenues(_ venues: [String: LoomLocationVenue]) { self.venues.merge(venues) { $1 } }
    func locationSetChoices(exact: LoomLocationVenue?, city: LoomLocationVenue?) { (exactChoice, cityChoice) = (exact, city) }
    func locationSetStoryResult(_ result: LoomLocationVenue, country: String?) { storyResult = (result, country) }
}

extension LocationLoomScreens {
    static func picker(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context else { return nil }
        let interaction: (any LocationChatInteraction)? = args.native("interaction")
        let destination: SelectLocationDestination = args.native("destination") ?? (args.state["destination"] == "select" ? .select : .chat)
        let analyticsContext: AnalyticsContext? = args.native("analyticsContext")
        let selectCallback: ((TelegramMediaMap) -> Void)? = args.native("select")
        let storySelection: ((MediaArea.Venue, String, String?) -> Void)? = args.native("story")
        let peerId = destination == .chat ? (interaction?.locationPeerId ?? context.peerId) : context.peerId
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let session = LocationPickerHost(peerId: (interaction?.locationPeerId ?? context.peerId).toInt64(), isStory: destination.isStory) { invoke in
            guard let interaction else { return invoke() }
            LocationAppActions.confirmSend(interaction, analyticsContext: Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: origin), invoke: invoke)
        }
        var state: [String: Value] = ["destination": .string(destination.loomName)]
        switch destination {
        case let .story(coordinate?) where CLLocationCoordinate2DIsValid(coordinate): state["initialFocus"] = coordinate.loomValue
        case let .business(coordinate?): state["initialFocus"] = coordinate.loomValue
        default: break
        }
        let onResult: (Value) -> Void = { result in
            guard case let .record(fields) = result else { return }
            switch fields["kind"]?.text {
            case "location":
                let venueId = fields["venue"].flatMap { $0 == .null ? nil : $0.text }
                let map: TelegramMediaMap
                if let venueId {
                    guard let v = session.venues[venueId] else { return }
                    map = TelegramMediaMap(latitude: v.latitude, longitude: v.longitude, heading: nil, accuracyRadius: nil, venue: mapVenue(v), liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
                } else if let c = fields["location"].flatMap(CLLocationCoordinate2D.init(loomValue:)) {
                    map = TelegramMediaMap(latitude: c.latitude, longitude: c.longitude, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
                } else { return }
                if let selectCallback { selectCallback(map) } else { interaction?.sendPickedLocation(CLLocationCoordinate2D(latitude: map.latitude, longitude: map.longitude), map.venue) }
            case "story":
                guard let storySelection, let r = session.storyResult, let title = fields["title"]?.asString else { return }
                DispatchQueue.main.async { storySelection(storyArea(r.venue), title, r.country) }
            case "choice":
                let choice = fields["id"]?.text == "exact" ? session.exactChoice : (fields["id"]?.text == "city" ? session.cityChoice : nil)
                guard let storySelection, let choice, let title = fields["title"]?.asString else { return }
                DispatchQueue.main.async { storySelection(storyArea(choice), title, choice.country) }
            default: break
            }
        }
        return LoomScreenConfiguration(state: state,
            media: { element, changed in
                guard element.style.image.hasPrefix(LocationPickerMap.prefix) else { return nil }
                let map = LocationPickerMap(session: session, accessibilityLabel: element.style.accessibilityLabel, changed: changed)
                session.mapView = map; return map
            },
            modal: { screen, interactions, size in _ = screen.hostObject("locationPicker.host") { session }; return origin.makeFeatureModal(screen, interactions, size) },
            meta: ["analytics": .string(destination == .chat ? AnalyticsScreen.chatAttachLocation.rawValue : AnalyticsScreen.appLocationPicker.rawValue)],
            onResult: onResult
        )
    }
}

private final class LocationPickerMap: NSObject, LoomNativeControl, MKMapViewDelegate {
    static let prefix = "locationPicker:"
    private let map = MKMapView(), changed: (Value) -> Void, requestDisposable = MetaDisposable()
    private weak var host: LocationPickerHost?, handlerWindow: Window?
    private var mode: String?, pinY: CGFloat = 0, dragReported = false
    var view: NSView { map }
    var isLaidOut: Bool { !map.bounds.isEmpty }

    init(session: LocationPickerHost, accessibilityLabel: String, changed: @escaping (Value) -> Void) {
        (self.host, self.changed) = (session, changed)
        super.init()
        map.mapType = .standard; (map.isZoomEnabled, map.isScrollEnabled) = (true, true)
        map.showsZoomControls = false; map.wantsLayer = true; map.delegate = self; map.setAccessibilityLabel(accessibilityLabel)
        map.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(mapFrameChanged(_:)), name: MKMapView.frameDidChangeNotification, object: map)
        requestDisposable.set((requestUserLocation() |> deliverOnMainQueue).start(next: { [weak self] _ in self?.map.showsUserLocation = true }, error: { [weak self] _ in self?.reportDenied(request: true) }))
    }
    deinit {
        NotificationCenter.default.removeObserver(self, name: MKMapView.frameDidChangeNotification, object: map)
        requestDisposable.dispose(); handlerWindow?.removeAllHandlers(for: self); map.showsUserLocation = false; map.delegate = nil
    }

    @objc private func mapFrameChanged(_: Notification) {
        installHandlers(map.window as? Window)
        if isLaidOut { host?.mapDidLayout(self) }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let parts = element.style.image.dropFirst(Self.prefix.count).split(separator: ":").map(String.init)
        guard parts.count == 6, let pinY = Double(parts[4]), ["map", "satellite", "hybrid"].contains(parts[2]) else { return }
        let mapType: MKMapType = switch parts[2] { case "map": .standard; case "satellite": .satellite; case "hybrid": .hybrid; default: map.mapType }
        if map.mapType != mapType { map.mapType = mapType }
        (mode, self.pinY) = (parts[0], pinY)
        installHandlers(map.window as? Window)
    }
    private func installHandlers(_ window: Window?) {
        if handlerWindow === window { return }
        handlerWindow?.removeAllHandlers(for: self); handlerWindow = window
        guard let window else { return }
        window.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self, !self.dragReported else { return .rejected }
            self.dragReported = true; self.report("drag"); return .rejected
        }, with: self, for: .leftMouseDragged, priority: .modal)
        let collapse: (NSEvent) -> KeyHandlerResult = { [weak self] event in
            guard let self else { return .rejected }
            if event.type == .leftMouseDown { self.dragReported = false }
            if self.mode == "expanded", let hit = self.map.window?.contentView?.hitTest(event.locationInWindow), hit === self.map || hit.isDescendant(of: self.map) { self.report("collapse", pin: true) }
            return .rejected
        }
        window.set(mouseHandler: collapse, with: self, for: .leftMouseDown, priority: .modal)
        window.set(mouseHandler: collapse, with: self, for: .scrollWheel, priority: .modal)
    }
    private func report(_ event: String, _ fields: [String: Value] = [:], pin: Bool = false) {
        var record = fields; record["event"] = .string(event)
        if pin {
            let point = NSMakePoint(floor(map.bounds.midX), map.isFlipped ? pinY : map.bounds.height - pinY)
            let c = map.convert(point, toCoordinateFrom: map)
            record["latitude"] = .double(c.latitude); record["longitude"] = .double(c.longitude)
        }
        DispatchQueue.main.async { [weak self] in self?.changed(.record(record)) }
    }
    private func reportDenied(request: Bool) { report("denied", ["request": .bool(request)], pin: true) }
    func zoom(_ factor: Double) {
        guard isLaidOut, let camera = map.camera.copy() as? MKMapCamera else { return }
        camera.altitude *= factor; map.setCamera(camera, animated: true)
    }
    func focus(_ coordinate: CLLocationCoordinate2D?, span: Double, animated: Bool) {
        map.setRegion(MKCoordinateRegion(center: coordinate ?? map.userLocation.coordinate, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)), animated: animated)
    }
    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        guard let l = userLocation.location else { return }
        report("user", ["latitude": .double(l.coordinate.latitude), "longitude": .double(l.coordinate.longitude), "accuracy": .double(l.horizontalAccuracy)])
    }
    func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) { report("will") }
    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) { report("did", pin: true) }
    func mapView(_ mapView: MKMapView, didFailToLocateUserWithError error: Error) { if "\(error)".contains("Code=1") { reportDenied(request: false) } }
}
