import LoomCore
import LoomAppKit
import LoomUI
import MapKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformMac
import PlatformServices

public final class LocationPinAnnotationView: MKAnnotationView {
    private let pinLayer = CALayer()
    static let liveIdentifier = "live-location-peer"
    private var avatarLayer: CALayer?
    private let avatarDisposable = MetaDisposable()
    private var activate: (() -> Void)?
    private var onActivate: (() -> Void)? { (annotation as? LiveLocationPin)?.recenter ?? activate }
    public override var annotation: MKAnnotation? { didSet { updateAvatar() } }
    private var pressed = false
    public override var isFlipped: Bool { false }

    public override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 60, height: 60)
        wantsLayer = true
        layer?.masksToBounds = false
        let scale = window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2
        if reuseIdentifier == Self.liveIdentifier {
            pinLayer.frame = CGRect(x: 9, y: 9, width: 42, height: 42)
            pinLayer.cornerRadius = 21
            if #available(macOS 10.15, *) { pinLayer.cornerCurve = .continuous }
            pinLayer.backgroundColor = CGColor(gray: 1, alpha: 1)
            pinLayer.shadowColor = CGColor(gray: 0, alpha: 1)
            pinLayer.shadowOpacity = 0.3
            pinLayer.shadowRadius = 2.5
            pinLayer.shadowOffset = .zero
            pinLayer.shadowPath = CGPath(ellipseIn: pinLayer.bounds, transform: nil)
            let avatar = CALayer()
            (avatar.frame, avatar.contentsScale) = (CGRect(x: 10, y: 10, width: 40, height: 40), scale)
            avatarLayer = avatar
        } else {
            pinLayer.contents = TelegramThemeHooks.shared.darkAppearance().icons[.locationMapPin]
            pinLayer.frame = CGRect(x: 10, y: 30, width: 40, height: 46)
            pinLayer.contentsScale = scale
        }
        layer?.addSublayer(pinLayer)
        if let avatarLayer { layer?.addSublayer(avatarLayer) }
        updateAvatar()
    }

    deinit { avatarDisposable.dispose() }

    convenience init(annotation: MKAnnotation, activate: @escaping () -> Void) {
        self.init(annotation: annotation, reuseIdentifier: nil)
        self.activate = activate
    }

    public required convenience init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateAvatar() {
        guard let avatarLayer, let pin = annotation as? LiveLocationPin, let peer = pin.peer else { return }
        let scale = window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2
        avatarLayer.contentsScale = scale
        let photo = PeerPhoto.peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil)
        avatarDisposable.set((peerAvatarImage(account: pin.account, photo: photo, displayDimensions: CGSize(width: 40, height: 40), scale: scale, font: .avatar(14)) |> deliverOnMainQueue).start(next: { [weak avatarLayer] image, _ in avatarLayer?.contents = image }))
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if avatarLayer != nil { updateAvatar() }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if avatarLayer != nil { updateAvatar() } else { pinLayer.contentsScale = window?.backingScaleFactor ?? 2 }
    }

    public override func mouseDown(with event: NSEvent) {
        guard onActivate != nil else { super.mouseDown(with: event); return }
        pressed = true
    }

    public override func mouseUp(with event: NSEvent) {
        guard let onActivate else { super.mouseUp(with: event); return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        guard pressed else { return }
        pressed = false
        if inside { onActivate() }
    }

    public override func isAccessibilityElement() -> Bool { onActivate != nil ? true : super.isAccessibilityElement() }
    public override func accessibilityRole() -> NSAccessibility.Role? { onActivate != nil ? .button : super.accessibilityRole() }
    public override func accessibilityLabel() -> String? { onActivate != nil ? L.voiceOver.commonLocation : super.accessibilityLabel() }

    public override func accessibilityPerformPress() -> Bool {
        guard let onActivate else { return super.accessibilityPerformPress() }
        onActivate()
        return true
    }
    public static var reuseIdentifier: String { "peer" }
}

public extension MKMapView {
    func focusVenue(at userLocation: CLLocationCoordinate2D) { focus(userLocation, delta: 0.005, animated: false) }

    internal func focus(_ center: CLLocationCoordinate2D, delta: CLLocationDegrees = 0.005, animated: Bool = false) {
        setRegion(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: delta, longitudeDelta: delta)), animated: animated)
    }

    internal func applyLoomAppearance(isDark: Bool) {
        let name: NSAppearance.Name
        if #available(macOS 10.14, *) { name = isDark ? .darkAqua : .aqua } else { name = isDark ? .vibrantDark : .aqua }
        if appearance?.name != name { appearance = NSAppearance(named: name) }
    }
}

extension CLLocationCoordinate2D: @retroactive Equatable {
    public static func == (lhs: CLLocationCoordinate2D, rhs: CLLocationCoordinate2D) -> Bool { lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude }
    var loomValue: Value { .record(["latitude": .double(latitude), "longitude": .double(longitude)]) }
    init?(loomValue: Value) {
        guard case let .record(fields) = loomValue, let latitude = fields["latitude"]?.asDouble,
              let longitude = fields["longitude"]?.asDouble else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        self = coordinate
    }
}

class LocationMapView: NSObject, LoomNativeControl, MKMapViewDelegate {
    let map = MKMapView()
    var view: NSView { map }
    private var changed: ((Value) -> Void)?
    private var request = ""
    private var pending: (CLLocationCoordinate2D, Double, Bool)?
    convenience init?(venue: Value, changed: @escaping (Value) -> Void) {
        guard let pin = CLLocationCoordinate2D(loomValue: venue) else { return nil }
        self.init()
        self.changed = changed
        let annotation = MKPointAnnotation()
        annotation.coordinate = pin
        map.addAnnotation(annotation)
    }

    override init() {
        super.init()
        map.delegate = self
        map.showsZoomControls = true
        (map.showsUserLocation, map.showsBuildings) = (true, true)
        map.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(mapFrameChanged(_:)), name: MKMapView.frameDidChangeNotification, object: map)
    }
    deinit {
        NotificationCenter.default.removeObserver(self, name: MKMapView.frameDidChangeNotification, object: map)
        map.delegate = nil
    }

    @objc private func mapFrameChanged(_: Notification) {
        guard !map.bounds.isEmpty else { return }
        layoutMap()
    }
    func layoutMap() {
        guard let (center, delta, animated) = pending, !map.bounds.isEmpty else { return }
        pending = nil
        map.focus(center, delta: delta, animated: animated)
    }
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard annotation is MKPointAnnotation else { return nil }
        return LocationPinAnnotationView(annotation: annotation) { [weak self] in self?.changed?("pin") }
    }
    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        guard let coordinate = userLocation.location?.coordinate, CLLocationCoordinate2DIsValid(coordinate) else { return }
        changed?(coordinate.loomValue)
    }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        map.applyLoomAppearance(isDark: theme.isDark)
        let key = element.style.image
        guard changed != nil, request != key else { return }
        let parts = key.dropFirst("venue-preview:".count).split(separator: ",")
        guard parts.count == 4, let lat = Double(parts[0]), let lon = Double(parts[1]),
              let delta = Double(parts[2]), (0.001...1).contains(delta) else { return }
        let center = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        guard CLLocationCoordinate2DIsValid(center) else { return }
        pending = (center, delta, animated && !request.isEmpty)
        request = key
        layoutMap()
    }
}

final class LiveLocationMap: LocationMapView {
    static let prefix = "location-preview:"
    private let mask = CAShapeLayer()
    private var radius: CGFloat = 0
    private let account: Account, initialPeer: Peer?, recenter: () -> Void
    private var resolvedAuthor: (id: PeerId, peer: Peer?)?, pin: LiveLocationPin?
    private let authorDisposable = MetaDisposable()
    private var recenterRequest = 0, followsPin = true, isSettingRegion = false, hasFocused = false

    init(account: Account, peer: Peer?, recenter: @escaping () -> Void) {
        (self.account, self.initialPeer, self.recenter) = (account, peer, recenter)
        super.init()
        map.wantsLayer = true
        map.layer?.mask = mask
        map.register(LocationPinAnnotationView.self, forAnnotationViewWithReuseIdentifier: LocationPinAnnotationView.liveIdentifier)
        if #available(macOS 11.0, *) { map.showsPitchControl = true }
    }

    deinit { authorDisposable.dispose() }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let parts = element.style.image.dropFirst(Self.prefix.count).split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 4, let latitude = Double(parts[0]), let longitude = Double(parts[1]), let request = Int(parts[3]) else { return }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }
        map.setAccessibilityLabel(element.style.accessibilityLabel)
        super.update(element, theme: theme, animated: animated)
        let radius = theme.colors["background"] == theme.colors["card"] ? 0 : element.style.cornerRadius
        if self.radius != radius { self.radius = radius; updateMask() }
        let authorId = Int64(parts[2]).map(PeerId.init)
        if let authorId, resolvedAuthor?.id != authorId {
            resolvedAuthor = (authorId, nil)
            authorDisposable.set((TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: authorId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, self.resolvedAuthor?.id == authorId else { return }
                self.resolvedAuthor = (authorId, peer?._asPeer())
                if let current = self.pin?.coordinate { self.applyPin(coordinate: current, peer: peer?._asPeer() ?? self.initialPeer) }
            }))
        } else if authorId == nil {
            resolvedAuthor = nil
            authorDisposable.set(nil)
        }
        let peer = resolvedAuthor?.peer ?? initialPeer, moved = pin?.coordinate != coordinate
        if moved || !arePeersEqual(pin?.peer, peer) { applyPin(coordinate: coordinate, peer: peer) }
        if recenterRequest != request {
            recenterRequest = request
            followsPin = true
            focusPin(animated: true)
        } else if moved && followsPin { focusPin(animated: animated && hasFocused) }
    }

    private func applyPin(coordinate: CLLocationCoordinate2D, peer: Peer?) {
        if let pin { map.removeAnnotation(pin) }
        let pin = LiveLocationPin(coordinate: coordinate, account: account, peer: peer, recenter: recenter)
        self.pin = pin
        map.addAnnotation(pin)
    }

    private func updateMask() {
        let bounds = map.bounds
        withoutLayerActions {
            mask.frame = bounds
            mask.path = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }

    override func layoutMap() {
        if mask.frame != map.bounds { updateMask() }
        if !hasFocused { focusPin(animated: false) }
    }

    private func focusPin(animated: Bool) {
        guard let pin, !map.bounds.isEmpty else { return }
        isSettingRegion = true
        map.focus(pin.coordinate, delta: 0.05, animated: animated)
        isSettingRegion = false
        hasFocused = true
    }

    override func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        annotation is LiveLocationPin ? mapView.dequeueReusableAnnotationView(withIdentifier: LocationPinAnnotationView.liveIdentifier, for: annotation) : nil
    }

    func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
        guard hasFocused, !isSettingRegion, let event = Platform.current.input.nativeEvent,
              event.window === mapView.window, mapView.bounds.contains(mapView.convert(event.locationInWindow, from: nil)) else { return }
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDragged, .scrollWheel, .magnify, .rotate, .gesture, .swipe: followsPin = false
        default: break
        }
    }
}

final class LiveLocationPin: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D, account: Account, peer: Peer?, recenter: () -> Void
    init(coordinate: CLLocationCoordinate2D, account: Account, peer: Peer?, recenter: @escaping () -> Void) {
        (self.coordinate, self.account, self.peer, self.recenter) = (coordinate, account, peer, recenter)
    }
}
