import AppAnalytics
import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import MapKit
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

private final class LocationPlaceholderVenueImages: LocationVenueImages {
    let imageSource: LoomImageSource

    init(fallback: LoomImageSource?) {
        self.imageSource = fallback ?? LoomImagePipeline()
    }

    func updateVenueIcons(_ icons: [String: TelegramMediaImage], account: Account) {
    }

    func iconName(_ key: String) -> String {
        "media:" + key
    }
}

final class LocationPickerSession {
    struct Venue {
        let media: TelegramMediaMap
        let queryId: Int64
        let resultId: String
    }

    struct StoryResult {
        let venue: MediaArea.Venue
        let title: String
        let country: String?
    }

    let context: any AccountContextProtocol
    let peerId: PeerId
    let isStory: Bool
    let venueImages: any LocationVenueImages
    var images: LoomImageSource { venueImages.imageSource }
    private let bot = Promise<PeerId?>()
    private var cache: [String: ChatContextResultCollection] = [:]
    private var previous: ChatContextResultCollection?
    private var lastQuery: String?
    private(set) var venues: [String: Venue] = [:]
    private(set) var choices = StoryLocationChoices()
    private var resolvedChoices: [String: StoryLocationChoices] = [:]
    var storyResult: StoryResult?
    weak var mapView: LocationPickerMap?
    weak var modal: LoomModalController?
    private var pendingFocus: ((LocationPickerMap) -> Void)?
    private weak var attachedWindow: NSWindow?
    private var resizeObserver: NSObjectProtocol?
    private var heightUpdate: ((Value) -> Void)?
    private(set) var height: CGFloat
    private let storyDisposable = MetaDisposable()

    init(context: any AccountContextProtocol, peerId: PeerId, isStory: Bool, height: CGFloat) {
        self.context = context
        self.peerId = peerId
        self.isStory = isStory
        self.height = height
        let fallback = (context as? LoomUIContextProviding)?.loomImages
        self.venueImages = LocationUIHooks.makeVenueImages(fallback) ?? LocationPlaceholderVenueImages(fallback: fallback)
        bot.set(.single(nil) |> then(context.engine.peers.resolvePeerByName(name: "foursquare", referrer: nil) |> mapToSignal { result -> Signal<PeerId?, NoError> in
            switch result {
            case .progress:
                return .never()
            case let .result(peer):
                return .single(peer?._asPeer().id)
            }
        }))
    }

    deinit {
        close()
    }

    func close() {
        storyDisposable.dispose()
        detach()
    }

    func venues(location: CLLocationCoordinate2D?, query: String, ready: Bool, update: @escaping (Value) -> Void) -> () -> Void {
        guard ready else {
            update(LocationPickerLoomLibrary.venuesRecord(nil, loading: true, query: "", session: self))
            return {}
        }
        let queryChanged = lastQuery != nil && lastQuery != query
        lastQuery = query
        let immediate = !queryChanged || query.isEmpty || cache[query] != nil
        let isStory = self.isStory
        let context = self.context
        let peerId = self.peerId
        let signal = bot.get() |> deliverOnMainQueue |> mapToSignal { [weak self] botId -> Signal<(ChatContextResultCollection?, Bool, String), NoError> in
            guard let self, let botId, let location else {
                return .single((nil, botId == nil, ""))
            }
            let key = isStory ? "\(location.latitude),\(location.longitude):\(query)" : query
            let cached = self.cache[key]
            let first = Signal<(ChatContextResultCollection?, Bool, String), NoError>.single((cached ?? (isStory ? nil : self.previous), cached == nil, query))
            guard cached == nil else { return first }
            let request = context.engine.messages.requestChatContextResults(botId: botId, peerId: peerId, query: query, location: .single((location.latitude, location.longitude)), offset: "")
                |> `catch` { _ -> Signal<RequestChatContextResultsResult?, NoError> in .complete() }
                |> deliverOnMainQueue
                |> map { [weak self] result -> (ChatContextResultCollection?, Bool, String) in
                    if let result, let self {
                        self.cache[key] = result.results
                    }
                    self?.previous = result?.results
                    return (result?.results, false, query)
                }
            return first |> then(request)
        } |> deliverOnMainQueue
        let delayed: Signal<(ChatContextResultCollection?, Bool, String), NoError> = immediate ? signal : (signal |> delay(0.2, queue: Queue.mainQueue()))
        let disposable = delayed.start(next: { [weak self] collection, loading, answerQuery in
            guard let self else { return }
            update(LocationPickerLoomLibrary.venuesRecord(collection, loading: loading, query: answerQuery, session: self))
        })
        return { disposable.dispose() }
    }

    func register(_ venues: [String: Venue], icons: [String: TelegramMediaImage]) {
        self.venues.merge(venues) { $1 }
        venueImages.updateVenueIcons(icons, account: context.account)
    }

    func storyChoices(_ location: CLLocation?, update: @escaping (Value) -> Void) -> () -> Void {
        let key = location.map { "\($0.coordinate.latitude),\($0.coordinate.longitude)" }
        let deliver: (StoryLocationChoices) -> Void = { [weak self] choices in
            self?.choices = choices
            update(.record([
                "exact": LocationPickerLoomLibrary.choiceRecord(choices.exact, id: "exact"),
                "city": LocationPickerLoomLibrary.choiceRecord(choices.city, id: "city"),
            ]))
        }
        if let key, let resolved = resolvedChoices[key] {
            deliver(resolved)
            return {}
        }
        var lookups = 0
        var latest = StoryLocationChoices()
        let disposable = (StoryLocationChoices.resolve(location) |> deliverOnMainQueue).start(next: { choices in
            lookups += 1
            latest = choices
            deliver(choices)
        }, completed: { [weak self] in
            if lookups > 1, let key {
                self?.resolvedChoices[key] = latest
            }
        })
        return { disposable.dispose() }
    }

    func choice(_ id: String) -> StoryLocationChoice? {
        switch id {
        case "exact": return choices.exact
        case "city": return choices.city
        default: return nil
        }
    }

    func resolveStory(location: CLLocationCoordinate2D?, venueId: String?, done: @escaping () -> Void) {
        let venue = venueId.flatMap { venues[$0] }
        let media: TelegramMediaMap
        if let venue {
            media = venue.media
        } else if venueId != nil {
            return
        } else if let location {
            media = TelegramMediaMap(latitude: location.latitude, longitude: location.longitude, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
        } else {
            return
        }
        let placemark = reverseGeocodeLocation(latitude: media.latitude, longitude: media.longitude)
            |> timeout(2, queue: Queue.mainQueue(), alternate: .single(nil))
            |> take(1) |> deliverOnMainQueue
        storyDisposable.set(placemark.start(next: { [weak self] placemark in
            guard let self else { return }
            let address = media.address ?? placemark.flatMap { value in
                value.countryCode.map { MapGeoAddress(country: $0, state: value.state, city: value.city, street: value.street) }
            }
            let title = media.venue?.title ?? placemark?.street ?? placemark?.city ?? placemark?.country ?? L.location.modalControllerLocation
            let area = MediaArea.Venue(latitude: media.latitude, longitude: media.longitude, venue: media.venue, address: address, queryId: venue?.queryId, resultId: venue?.resultId)
            self.storyResult = StoryResult(venue: area, title: title, country: placemark?.countryCode)
            done()
        }))
    }

    func focus(_ apply: @escaping (LocationPickerMap) -> Void) {
        if let mapView, mapView.isLaidOut {
            apply(mapView)
        } else {
            pendingFocus = apply
        }
    }

    func mapDidLayout(_ map: LocationPickerMap) {
        guard let apply = pendingFocus else { return }
        pendingFocus = nil
        apply(map)
    }

    func watchHeight(_ update: @escaping (Value) -> Void) -> () -> Void {
        heightUpdate = update
        update(.double(Double(height)))
        return { [weak self] in self?.heightUpdate = nil }
    }

    func attach(_ window: NSWindow?) {
        if attachedWindow === window { return }
        detach()
        guard let window else { return }
        attachedWindow = window
        resize(window)
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
            guard let self, let window else { return }
            self.resize(window)
        }
    }

    private func resize(_ window: NSWindow) {
        guard let size = window.contentView?.frame.size else { return }
        let height = LocationPickerLoomLibrary.modalHeight(windowHeight: size.height)
        guard height != self.height else { return }
        self.height = height
        modal?.modal?.resize(with: NSMakeSize(LocationPickerLoomLibrary.width, height), animated: false)
        heightUpdate?(.double(Double(height)))
    }

    private func detach() {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        resizeObserver = nil
        attachedWindow = nil
    }
}

enum LocationPickerLoomLibrary {
    struct Screen {
        let state: [String: Value]
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let images: LoomImageSource
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let meta: [String: Value]
        let onResult: (Value) -> Void
        let onClose: () -> Void
        let session: LocationPickerSession
    }

    static let width: CGFloat = 360

    static func modalHeight(windowHeight: CGFloat) -> CGFloat {
        max(0, min(windowHeight - 70, 500))
    }

    static func initialHeight() -> CGFloat {
        guard let size = (NSApp.keyWindow ?? NSApp.mainWindow)?.contentView?.frame.size else { return 500 }
        return modalHeight(windowHeight: size.height)
    }

    static func make(
        context: any AccountContextProtocol,
        interaction: (any LocationChatInteraction)?,
        destination: SelectLocationDestination,
        analyticsContext: AnalyticsContext?,
        height: CGFloat? = nil,
        selectCallback: ((TelegramMediaMap) -> Void)?,
        storySelection: ((MediaArea.Venue, String, String?) -> Void)?
    ) -> Screen {
        let peerId = destination == .chat ? (interaction?.locationPeerId ?? context.peerId) : context.peerId
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let getAnalyticsContext = {
            Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: origin)
        }
        let modalHeight = height ?? initialHeight()
        let session = LocationPickerSession(context: context, peerId: interaction?.locationPeerId ?? context.peerId, isStory: destination.isStory, height: modalHeight)
        let libraries = LoomLibraries([LoomTelegramLibraries.locationPicker])

        libraries.implementSource("locationPicker.venues") { args, _, update in
            session.venues(location: args.first.flatMap(coordinate), query: args.count > 1 ? args[1].text : "", ready: args.count > 2 && args[2].isTruthy, update: update)
        }
        libraries.implementSource("locationPicker.storyChoices") { args, _, update in
            let location = args.first.flatMap(coordinate).map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
            return session.storyChoices(location, update: update)
        }
        libraries.implementSource("locationPicker.address") { args, _, update in
            update(.null)
            guard let location = args.first.flatMap(coordinate) else { return {} }
            let disposable = (reverseGeocodeLocation(latitude: location.latitude, longitude: location.longitude) |> deliverOnMainQueue).start(next: { placemark in
                if let placemark {
                    update(addressRecord(placemark))
                }
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("locationPicker.height") { _, _, update in
            session.watchHeight(update)
        }
        libraries.implement("locationPicker.distance") { args in
            let formatter = MKDistanceFormatter()
            formatter.unitStyle = .full
            formatter.locale = Locale(identifier: appAppearance.language.languageCode)
            return .string(formatter.string(fromDistance: args.first?.asDouble ?? 0))
        }
        libraries.implementAction("locationPicker.focus") { args, _ in
            let target = args.first ?? .null
            if target.text == "user" {
                session.focus { $0.focusUser() }
            } else if let coordinate = coordinate(target) {
                session.focus { $0.focus(coordinate) }
            }
        }
        libraries.implementAction("locationPicker.confirm") { args, call in
            let event = args.first?.text ?? ""
            let venue = args.count > 1 ? args[1] : .null
            guard let interaction else {
                call.send(event, [venue])
                return
            }
            LocationAppActions.confirmSend(interaction, analyticsContext: getAnalyticsContext(), invoke: {
                call.send(event, [venue])
            })
        }
        libraries.implementAction("locationPicker.storyVenue") { args, call in
            let event = args.first?.text ?? ""
            let location = args.count > 1 ? coordinate(args[1]) : nil
            let venueId = args.count > 2 && args[2] != .null ? args[2].text : nil
            session.resolveStory(location: location, venueId: venueId) {
                call.send(event, [])
            }
        }

        let media: LoomNativeControlFactory = { element, changed in
            guard element.style.image.hasPrefix(LocationPickerMap.prefix) else { return nil }
            let map = LocationPickerMap(session: session, accessibilityLabel: element.style.accessibilityLabel, changed: changed)
            session.mapView = map
            return map
        }

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, size in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            screen.analyticsContext = origin
            modal.analyticsContext = origin
            session.modal = modal
            return modal
        }

        var state: [String: Value] = ["destination": .string(destination.loomName)]
        switch destination {
        case let .story(coordinate?) where CLLocationCoordinate2DIsValid(coordinate):
            state["initialFocus"] = record(coordinate)
        case let .business(coordinate?):
            state["initialFocus"] = record(coordinate)
        default:
            break
        }

        let onResult: (Value) -> Void = { result in
            guard case let .record(fields) = result else { return }
            switch fields["kind"]?.text {
            case "location":
                let venueId = fields["venue"].flatMap { $0 == .null ? nil : $0.text }
                let map: TelegramMediaMap
                if let venueId {
                    guard let venue = session.venues[venueId] else { return }
                    map = venue.media
                } else if let coordinate = fields["location"].flatMap(coordinate) {
                    map = TelegramMediaMap(latitude: coordinate.latitude, longitude: coordinate.longitude, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
                } else {
                    return
                }
                if let selectCallback {
                    selectCallback(map)
                } else {
                    interaction?.sendPickedLocation(CLLocationCoordinate2D(latitude: map.latitude, longitude: map.longitude), map.venue)
                }
            case "story":
                guard let storySelection, let result = session.storyResult else { return }
                DispatchQueue.main.async {
                    storySelection(result.venue, result.title, result.country)
                }
            case "choice":
                guard let storySelection, let choice = fields["id"].flatMap({ session.choice($0.text) }),
                      let title = session.modal?.screen.loomView?.runtime.value(of: "selectedChoiceTitle")?.asString else { return }
                DispatchQueue.main.async {
                    storySelection(choice.venue, title, choice.venue.address?.country)
                }
            default:
                break
            }
        }

        return Screen(
            state: state,
            libraries: libraries,
            media: media,
            images: session.images,
            modal: modal,
            meta: [
                "height": .double(Double(modalHeight)),
                "analytics": .string(destination == .chat ? AnalyticsScreen.chatAttachLocation.rawValue : AnalyticsScreen.appLocationPicker.rawValue),
            ],
            onResult: onResult,
            onClose: { session.close() },
            session: session
        )
    }

    static func coordinate(_ value: Value) -> CLLocationCoordinate2D? {
        guard case let .record(fields) = value, let latitude = fields["latitude"]?.asDouble, let longitude = fields["longitude"]?.asDouble else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    static func record(_ coordinate: CLLocationCoordinate2D) -> Value {
        .record(["latitude": .double(coordinate.latitude), "longitude": .double(coordinate.longitude)])
    }

    private static func addressRecord(_ placemark: ReverseGeocodedPlacemark) -> Value {
        .record([
            "street": placemark.street.map(Value.string) ?? .null,
            "city": placemark.city.map(Value.string) ?? .null,
            "country": placemark.country.map(Value.string) ?? .null,
        ])
    }

    static func choiceRecord(_ choice: StoryLocationChoice?, id: String) -> Value {
        guard let choice else { return .null }
        return .record([
            "id": .string(id),
            "placemark": choice.placemark.map(addressRecord) ?? .null,
            "latitude": .double(choice.venue.latitude),
            "longitude": .double(choice.venue.longitude),
        ])
    }

    static func venuesRecord(_ collection: ChatContextResultCollection?, loading: Bool, query: String, session: LocationPickerSession) -> Value {
        var items: [Value] = []
        var venues: [String: LocationPickerSession.Venue] = [:]
        var icons: [String: TelegramMediaImage] = [:]
        var colors: [String: Value] = [:]
        for result in collection?.results ?? [] {
            let id = "\(result.queryId)_\(result.id)"
            guard case .externalReference = result else {
                items.append(.record(["reference": .string("internal"), "id": .string(id)]))
                continue
            }
            var item: [String: Value] = ["reference": .string("external"), "id": .string(id)]
            let venue: MapVenue?
            if case let .mapLocation(media, _) = result.message {
                venues[id] = LocationPickerSession.Venue(media: media, queryId: result.queryId, resultId: result.id)
                item["message"] = .string("mapLocation")
                venue = media.venue
            } else {
                venue = nil
            }
            item["title"] = venue.map { .string($0.title) }
            item["address"] = venue?.address.map(Value.string)
            if let venueType = venue?.type {
                let key = "venue:\(venueType)"
                let resource = HttpReferenceMediaResource(url: "https://ss3.4sqi.net/img/categories_v2/\(venueType)_88.png", size: nil)
                let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 60, height: 60), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(resource.url.hashValue)), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                icons[key] = image
                item["icon"] = .string(session.venueImages.iconName(key))
            }
            let type = venue?.type ?? ""
            if colors[type] == nil {
                colors[type] = .string(hex(venueIconColor(type: type)))
            }
            item["color"] = colors[type]
            items.append(.record(item))
        }
        session.register(venues, icons: icons)
        return .record([
            "loading": .bool(loading),
            "query": .string(query),
            "items": .list(items),
        ])
    }

    private static func hex(_ color: NSColor) -> String {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let value = (Int(round(rgb.redComponent * 255)) << 16) | (Int(round(rgb.greenComponent * 255)) << 8) | Int(round(rgb.blueComponent * 255))
        return String(format: "#%06x", value)
    }
}

extension SelectLocationDestination {
    var loomName: String {
        switch self {
        case .chat: return "chat"
        case .business: return "business"
        case .select: return "select"
        case .story: return "story"
        }
    }
}

final class LocationPickerMap: NSView, LoomNativeControl, MKMapViewDelegate {
    static let prefix = "locationPicker:"

    private let map = MKMapView()
    private var zoomControl: NSView?
    private let changed: (Value) -> Void
    private weak var session: LocationPickerSession?
    private let requestDisposable = MetaDisposable()
    private var mode = "normal"
    private var fullHeight: CGFloat = 0
    private var focusedUser = false
    private var hasState = false
    private var dragReported = false
    private weak var handlerWindow: Window?

    var view: NSView { self }
    var isLaidOut: Bool { !map.bounds.isEmpty }

    override var isFlipped: Bool { true }

    init(session: LocationPickerSession, accessibilityLabel: String, changed: @escaping (Value) -> Void) {
        self.session = session
        self.changed = changed
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(map)
        map.mapType = .standard
        map.isZoomEnabled = true
        map.isScrollEnabled = true
        if #available(macOS 11.0, *) {
            map.showsZoomControls = false
            let zoomControl = MKZoomControl(mapView: map)
            addSubview(zoomControl)
            self.zoomControl = zoomControl
        } else {
            map.showsZoomControls = true
        }
        map.wantsLayer = true
        map.delegate = self
        map.setAccessibilityLabel(accessibilityLabel)
        requestDisposable.set((requestUserLocation() |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.map.showsUserLocation = true
        }, error: { [weak self] _ in
            self?.reportDenied(request: true)
        }))
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        requestDisposable.dispose()
        handlerWindow?.removeAllHandlers(for: self)
        map.delegate = nil
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let parts = element.style.image.dropFirst(Self.prefix.count).split(separator: ":").map(String.init)
        guard parts.count == 2 else { return }
        let height = CGFloat(Double(parts[1]) ?? 0)
        let modeChanged = parts[0] != mode || height != fullHeight
        let animate = animated && hasState
        hasState = true
        mode = parts[0]
        fullHeight = height
        if let zoomControl {
            if mode != "expanded" {
                zoomControl.isHidden = false
            }
            zoomControl._change(opacity: mode == "expanded" ? 0 : 1, animated: animate, completion: { [weak self] completed in
                guard completed, let self, self.mode == "expanded" else { return }
                self.zoomControl?.isHidden = true
            })
        }
        if modeChanged {
            layoutMap(animated: animate)
        }
    }

    private var mapFrame: NSRect {
        let height = max(fullHeight, bounds.height)
        let y: CGFloat = mode == "expanded" ? 25 - floor(height / 2) : 0
        return NSMakeRect(0, y, bounds.width, height)
    }

    private func layoutMap(animated: Bool) {
        let frame = mapFrame
        if map.frame != frame {
            if animated && map.frame.size == frame.size {
                map._change(pos: frame.origin, animated: true, duration: 0.3, timingFunction: .spring)
            } else {
                map.delegate = nil
                map.frame = frame
                map.delegate = self
            }
        }
    }

    override func layout() {
        super.layout()
        if let zoomControl {
            zoomControl.setFrameOrigin(NSMakePoint(bounds.width - 10 - zoomControl.frame.width, bounds.height - 10 - zoomControl.frame.height))
        }
        layoutMap(animated: false)
        if isLaidOut {
            session?.mapDidLayout(self)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            map.showsUserLocation = false
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        session?.attach(window)
        installHandlers(window as? Window)
    }

    private func installHandlers(_ window: Window?) {
        if handlerWindow === window { return }
        handlerWindow?.removeAllHandlers(for: self)
        handlerWindow = window
        guard let window else { return }
        window.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self, !self.dragReported else { return .rejected }
            self.dragReported = true
            self.report("drag")
            return .rejected
        }, with: self, for: .leftMouseDragged, priority: .modal)
        let collapse: (NSEvent) -> KeyHandlerResult = { [weak self] event in
            guard let self else { return .rejected }
            if event.type == .leftMouseDown {
                self.dragReported = false
            }
            if self.mode == "expanded", let hit = self.window?.contentView?.hitTest(event.locationInWindow), hit === self.map || hit.isDescendant(of: self.map) {
                self.reportCollapse()
            }
            return .rejected
        }
        window.set(mouseHandler: collapse, with: self, for: .leftMouseDown, priority: .modal)
        window.set(mouseHandler: collapse, with: self, for: .scrollWheel, priority: .modal)
    }

    private func pinCoordinate() -> CLLocationCoordinate2D {
        let point = convert(NSMakePoint(floor((bounds.width - 40) / 2) + 20, floor(mapFrame.midY) - 2), to: nil)
        return map.convert(point, toCoordinateFrom: nil)
    }

    private func report(_ event: String, _ fields: [String: Value] = [:], pin: Bool = false) {
        var record = fields
        record["event"] = .string(event)
        if pin {
            let coordinate = pinCoordinate()
            record["latitude"] = .double(coordinate.latitude)
            record["longitude"] = .double(coordinate.longitude)
        }
        DispatchQueue.main.async { [weak self] in
            self?.changed(.record(record))
        }
    }

    private func reportDenied(request: Bool) {
        report("denied", ["request": .bool(request)], pin: true)
    }

    private func reportCollapse() {
        report("collapse", pin: true)
    }

    func focusUser() {
        let coordinate = map.userLocation.coordinate
        setRegion(coordinate, animated: focusedUser)
        focusedUser = true
    }

    func focus(_ coordinate: CLLocationCoordinate2D) {
        setRegion(coordinate, animated: true)
    }

    private func setRegion(_ center: CLLocationCoordinate2D, animated: Bool) {
        let span = MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
        map.setRegion(MKCoordinateRegion(center: center, span: span), animated: animated)
    }

    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        guard let location = userLocation.location else { return }
        report("user", [
            "latitude": .double(location.coordinate.latitude),
            "longitude": .double(location.coordinate.longitude),
            "accuracy": .double(location.horizontalAccuracy),
        ])
    }

    func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
        report("will")
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        report("did", pin: true)
    }

    func mapView(_ mapView: MKMapView, didFailToLocateUserWithError error: Error) {
        if "\(error)".contains("Code=1") {
            reportDenied(request: false)
        }
    }
}
