import AppAnalytics
import InputDataUI
import LoomCore
import LoomAppKit; import FoundationUtils
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum SelectLocationDestination: Equatable {
    case chat, select, business(PlatformCoordinate?), story(PlatformCoordinate?)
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

final class LocationPickerHost: LoomLocationPickerHost, LoomBoundLibrary {
    let locationPeerId: Int64, locationIsStory: Bool
    private let destination: SelectLocationDestination, origin: AnalyticsContext, confirm: (@escaping () -> Void) -> Void
    private let select: (TelegramMediaMap) -> Void, story: ((MediaArea.Venue, String, String?) -> Void)?
    private var venues: [String: LoomLocationVenue] = [:], exactChoice: LoomLocationVenue?, cityChoice: LoomLocationVenue?
    private var storyResult: (venue: LoomLocationVenue, country: String?)?
    private weak var mapView: LocationMapControl?
    private var pendingFocus: LocationMapControl.Focus?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let interaction: (any LocationChatInteraction)? = arguments.native("interaction")
        destination = arguments.native("destination") ?? (arguments.state["destination"] == "select" ? .select : .chat)
        let peerId = destination == .chat ? (interaction?.locationPeerId ?? context.peerId) : context.peerId
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
        (self.origin, locationPeerId, locationIsStory) = (origin, (interaction?.locationPeerId ?? context.peerId).toInt64(), destination.isStory)
        confirm = { invoke in
            guard let interaction else { return invoke() }
            LocationAppActions.confirmSend(interaction, analyticsContext: Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: origin), invoke: invoke)
        }
        select = arguments.native("select") ?? { map in
            if let coordinate = PlatformCoordinate(latitude: map.latitude, longitude: map.longitude) { interaction?.sendPickedLocation(coordinate, map.venue) }
        }
        story = arguments.native("story")
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["destination"] = .string(destination.loomName)
        switch destination {
        case let .business(point?), let .story(point?): screen.state["initialFocus"] = ["latitude": point.latitude, "longitude": point.longitude].loomValue
        default: break
        }
        screen.meta["analytics"] = .string((destination == .chat ? AnalyticsScreen.chatAttachLocation : .appLocationPicker).rawValue)
        screen.media = { [weak self] element, changed in
            guard let self, element.style.image.hasPrefix(LocationMapControl.prefix), let map = Platform.current.makeMapView(accessibilityLabel: element.style.accessibilityLabel) else { return nil }
            let control = LocationMapControl(map, focus: pendingFocus, changed: changed)
            (mapView, pendingFocus) = (control, nil)
            return control
        }
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("locationPicker.host") { self }
        origin.apply(to: screen)
    }

    func finish(_ result: Value) {
        guard case let .record(fields) = result else { return }
        switch fields["kind"]?.text {
        case "location":
            let picked: (latitude: Double, longitude: Double, venue: MapVenue?)
            if let venueId = fields["venue"].flatMap({ $0 == .null ? nil : $0.text }) {
                guard let v = venues[venueId] else { return }
                picked = (v.latitude, v.longitude, mapVenue(v))
            } else if case let .record(point)? = fields["location"], let latitude = point["latitude"]?.asDouble, let longitude = point["longitude"]?.asDouble,
                      let c = PlatformCoordinate(latitude: latitude, longitude: longitude) { picked = (c.latitude, c.longitude, nil) } else { return }
            select(TelegramMediaMap(latitude: picked.latitude, longitude: picked.longitude, heading: nil, accuracyRadius: nil, venue: picked.venue, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil))
        case "story":
            guard let story, let r = storyResult, let title = fields["title"]?.asString else { return }
            DispatchQueue.main.async { story(storyArea(r.venue), title, r.country) }
        case "choice":
            let choice = fields["id"]?.text == "exact" ? exactChoice : (fields["id"]?.text == "city" ? cityChoice : nil)
            guard let story, let choice, let title = fields["title"]?.asString else { return }
            DispatchQueue.main.async { story(storyArea(choice), title, choice.country) }
        default: break
        }
    }
    func locationFocus(latitude: Double?, longitude: Double?, span: Double, animated: Bool) {
        let focus = (latitude.flatMap { lat in longitude.flatMap { PlatformCoordinate(latitude: lat, longitude: $0) } }, span, animated)
        if let mapView { mapView.focus(focus) } else { pendingFocus = focus }
    }
    func locationZoom(factor: Double) { mapView?.zoom(factor) }
    func locationConfirmSend(_ invoke: @escaping () -> Void) { confirm(invoke) }
    func locationMergeVenues(_ venues: [String: LoomLocationVenue]) { self.venues.merge(venues) { $1 } }
    func locationSetChoices(exact: LoomLocationVenue?, city: LoomLocationVenue?) { (exactChoice, cityChoice) = (exact, city) }
    func locationSetStoryResult(_ result: LoomLocationVenue, country: String?) { storyResult = (result, country) }
}

final class LocationMapControl: LoomHostedControl {
    typealias Focus = (coordinate: PlatformCoordinate?, span: Double, animated: Bool)
    static let prefix = "locationPicker:"
    private let map: PlatformMapView, changed: (Value) -> Void, requestDisposable = MetaDisposable()
    private weak var handlerWindow: Window?
    private var mode: String?, pinY: CGFloat = 0, dragStartsOnMap = false, pendingFocus: Focus?, layout: PlatformObservation?

    init?(_ map: PlatformMapView, focus: Focus? = nil, changed: @escaping (Value) -> Void) {
        guard let host = map.host as? LoomHost else { return nil }
        (self.map, self.changed, pendingFocus) = (map, changed, focus)
        super.init(host)
        map.onEvent = { [weak self] in self?.handle($0) }
        layout = map.host.observeLayout { [weak self] in self?.mapFrameChanged() }
        requestDisposable.set((requestUserLocation() |> deliverOnMainQueue).start(next: { [weak self] _ in self?.map.showsUserLocation = true }, error: { [weak self] _ in self?.reportDenied(request: true) }))
    }
    deinit { layout?.cancel(); requestDisposable.dispose(); handlerWindow?.removeAllHandlers(for: self) }

    private func mapFrameChanged() {
        installHandlers(map.host.hostWindow as? Window)
        if let pendingFocus { focus(pendingFocus) }
    }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let parts = element.style.image.dropFirst(Self.prefix.count).split(separator: ":").map(String.init)
        guard parts.count == 6, let pinY = Double(parts[4]), let style = PlatformMapStyle(rawValue: parts[2]) else { return }
        (map.style, mode, self.pinY) = (style, parts[0], pinY)
        installHandlers(map.host.hostWindow as? Window)
        (map.host.parentHost as? LoomView)?.onWindowChange = { [weak self] change in
            if case let .attachment(window) = change { self?.installHandlers(window as? Window) }
        }
    }
    private func installHandlers(_ window: Window?) {
        if handlerWindow === window { return }
        handlerWindow?.removeAllHandlers(for: self); handlerWindow = window
        guard let window else { return }
        window.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.dragStartsOnMap else { return .rejected }
            self.dragStartsOnMap = false; self.report("drag"); return .rejected
        }, with: self, for: .mouseDragged, priority: .modal)
        let collapse: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] event in
            guard let self else { return .rejected }
            if event.kind == .mouseDown { self.dragStartsOnMap = self.contains(event) }
            if self.mode == "expanded", self.contains(event) { self.report("collapse", pin: true) }
            return .rejected
        }
        window.set(mouseHandler: collapse, with: self, for: .mouseDown, priority: .modal)
        window.set(mouseHandler: collapse, with: self, for: .scroll, priority: .modal)
    }
    private func contains(_ event: PlatformInputEvent) -> Bool { map.host.hostWindow?.host(at: event.locationInWindow)?.isWithin(map.host) == true }
    private func report(_ event: String, _ fields: [String: Value] = [:], pin: Bool = false) {
        var record = fields; record["event"] = .string(event)
        if pin {
            let bounds = map.host.bounds, c = map.coordinate(at: CGPoint(x: floor(bounds.midX), y: map.host.isFlipped ? pinY : bounds.height - pinY))
            record["latitude"] = (c?.latitude).loomValue; record["longitude"] = (c?.longitude).loomValue
        }
        DispatchQueue.main.async { [weak self] in self?.changed(.record(record)) }
    }
    private func reportDenied(request: Bool) { report("denied", ["request": .bool(request)], pin: true) }
    func zoom(_ factor: Double) { map.zoom(by: factor) }
    func focus(_ focus: Focus) {
        pendingFocus = map.host.bounds.isEmpty ? focus : nil
        if pendingFocus == nil { map.focus(focus.coordinate, span: focus.span, animated: focus.animated) }
    }
    private func handle(_ event: PlatformMapEvent) {
        switch event {
        case let .userLocation(fix): report("user", ["latitude": .double(fix.latitude), "longitude": .double(fix.longitude), "accuracy": .double(fix.accuracy)])
        case .regionWillChange: report("will")
        case .regionDidChange: report("did", pin: true)
        case .locationDenied: reportDenied(request: false)
        case .pinActivated, .userDragged: break
        }
    }
}
