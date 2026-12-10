import AppKit
import MapKit
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TGUIKit

public protocol LocationAvatarLayerHost: AnyObject {
    var layer: CALayer { get }
    func setDisplayView(_ view: NSView?)
    func updateScale(_ scale: CGFloat)
    func setPeer(account: Account, peer: Peer?)
}

public protocol LocationVenueImages: AnyObject {
    var imageSource: LoomImageSource { get }
    func updateVenueIcons(_ icons: [String: TelegramMediaImage], account: Account)
    func iconName(_ key: String) -> String
}

public enum LocationUIHooks {
    public static var makeAvatarLayer: (NSFont, CGRect, CGFloat) -> (any LocationAvatarLayerHost)? = { _, _, _ in nil }
    public static var makeVenueImages: (LoomImageSource?) -> (any LocationVenueImages)? = { _ in nil }
}

public enum LocationLoomLibrary {
    private final class Author {
        var peer: Peer?
    }

    private final class Store {
        var author: Author?

        func author(fallback: Peer?) -> Peer? {
            guard let author else { return fallback }
            return author.peer
        }
    }

    public static func make(context: any AccountContextProtocol, peer: Peer?) -> (libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = Store()
        let account = context.account
        let media: LoomNativeControlFactory = { element, changed in
            guard element.style.image.hasPrefix(LiveLocationMap.prefix) else { return nil }
            return LiveLocationMap(account: account, peer: peer, author: { [weak store] fallback in store?.author(fallback: fallback) ?? fallback }, recenter: { changed(.bool(true)) })
        }
        libraries.implementSource("location.livePreview") { args, _, update in
            let parts = (args.first?.text ?? "").split(separator: "_")
            guard parts.count == 3,
                  let peerId = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else { return {} }

            let messageId = MessageId(peerId: PeerId(peerId), namespace: namespace, id: id)
            let author = Author()
            store.author = author
            var revision = 0
            let disposable = (context.account.postbox.messageView(messageId) |> deliverOnMainQueue).start(next: { view in
                author.peer = view.message?.effectiveAuthor
                revision += 1
                let map = view.message?.media.first as? TelegramMediaMap
                update(.record([
                    "coordinate": map.map { .record(["latitude": .double($0.latitude), "longitude": .double($0.longitude)]) } ?? .null,
                    "revision": .int(revision),
                ]))
            })
            return {
                disposable.dispose()
                if store.author === author {
                    store.author = nil
                }
            }
        }
        return (libraries, media)
    }
}

private final class LiveLocationMap: NSView, LoomNativeControl, MKMapViewDelegate {
    static let prefix = "location-preview:"

    private let map = MKMapView()
    private let mask = CAShapeLayer()
    private let account: Account
    private let initialPeer: Peer?
    private let author: (Peer?) -> Peer?
    private let recenter: () -> Void
    private var pin: LiveLocationPin?
    private var radius: CGFloat = 0
    private var recenterRequest = 0
    private var followsPin = true
    private var isSettingRegion = false
    private var hasFocused = false

    var view: NSView { self }

    init(account: Account, peer: Peer?, author: @escaping (Peer?) -> Peer?, recenter: @escaping () -> Void) {
        self.account = account
        self.initialPeer = peer
        self.author = author
        self.recenter = recenter
        super.init(frame: .zero)
        wantsLayer = true
        layer?.mask = mask
        addSubview(map)
        map.delegate = self
        map.register(LiveLocationPinView.self, forAnnotationViewWithReuseIdentifier: LiveLocationPinView.reuseIdentifier)
        map.showsZoomControls = true
        map.showsUserLocation = true
        if #available(macOS 11.0, *) {
            map.showsPitchControl = true
        }
        map.showsBuildings = true
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        map.delegate = nil
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let parts = element.style.image.dropFirst(Self.prefix.count).split(separator: ",")
        guard parts.count == 4, let latitude = Double(parts[0]), let longitude = Double(parts[1]),
              let revision = Int(parts[2]), let request = Int(parts[3]) else { return }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }

        map.setAccessibilityLabel(element.style.accessibilityLabel)
        let appearanceName: NSAppearance.Name
        if #available(macOS 10.14, *) {
            appearanceName = theme.isDark ? .darkAqua : .aqua
        } else {
            appearanceName = theme.isDark ? .vibrantDark : .aqua
        }
        if map.appearance?.name != appearanceName {
            map.appearance = NSAppearance(named: appearanceName)
        }
        let radius = theme.colors["background"] == theme.colors["card"] ? 0 : element.style.cornerRadius
        if self.radius != radius {
            self.radius = radius
            needsLayout = true
        }

        let peer = revision == 0 ? initialPeer : author(initialPeer)
        let moved = pin?.coordinate.latitude != latitude || pin?.coordinate.longitude != longitude
        let peerChanged = !arePeersEqual(pin?.peer, peer)
        if moved || peerChanged {
            if let pin { map.removeAnnotation(pin) }
            let pin = LiveLocationPin(coordinate: coordinate, account: account, peer: peer, recenter: recenter)
            self.pin = pin
            map.addAnnotation(pin)
        }
        if recenterRequest != request {
            recenterRequest = request
            followsPin = true
            focusPin(animated: true)
        } else if moved && followsPin {
            focusPin(animated: animated && hasFocused)
        }
    }

    override func layout() {
        super.layout()
        map.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = bounds
        mask.path = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.commit()
        if !hasFocused {
            focusPin(animated: false)
        }
    }

    private func focusPin(animated: Bool) {
        guard let pin, !map.bounds.isEmpty else { return }
        isSettingRegion = true
        map.setRegion(MKCoordinateRegion(center: pin.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)), animated: animated)
        isSettingRegion = false
        hasFocused = true
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard annotation is LiveLocationPin else { return nil }
        return mapView.dequeueReusableAnnotationView(withIdentifier: LiveLocationPinView.reuseIdentifier, for: annotation)
    }

    func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
        guard hasFocused, !isSettingRegion, let event = NSApp.currentEvent,
              event.window === mapView.window, mapView.bounds.contains(mapView.convert(event.locationInWindow, from: nil)) else { return }
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDragged, .scrollWheel, .magnify, .rotate, .gesture, .swipe:
            followsPin = false
        default:
            break
        }
    }
}

private final class LiveLocationPin: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let account: Account
    let peer: Peer?
    let recenter: () -> Void

    init(coordinate: CLLocationCoordinate2D, account: Account, peer: Peer?, recenter: @escaping () -> Void) {
        self.coordinate = coordinate
        self.account = account
        self.peer = peer
        self.recenter = recenter
    }
}

private final class LiveLocationPinView: MKAnnotationView {
    static let reuseIdentifier = "live-location-peer"

    private let border = CALayer()
    private let avatar = LocationUIHooks.makeAvatarLayer(.avatar(14), CGRect(x: 10, y: 10, width: 40, height: 40), NSScreen.main?.backingScaleFactor ?? 2)
    private var pressed = false

    override var isFlipped: Bool { false }

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 60, height: 60)
        wantsLayer = true

        border.frame = CGRect(x: 9, y: 9, width: 42, height: 42)
        border.cornerRadius = 21
        if #available(macOS 10.15, *) {
            border.cornerCurve = .continuous
        }
        border.backgroundColor = NSColor.white.cgColor
        border.shadowColor = NSColor.black.cgColor
        border.shadowOpacity = 0.3
        border.shadowRadius = 2.5
        border.shadowOffset = .zero
        border.shadowPath = CGPath(ellipseIn: border.bounds, transform: nil)
        layer?.addSublayer(border)

        if let avatar {
            layer?.addSublayer(avatar.layer)
        }

        updateAvatar()
    }

    required init?(coder: NSCoder) { nil }

    override var annotation: MKAnnotation? {
        didSet { updateAvatar() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else {
            avatar?.setDisplayView(nil)
            return
        }
        avatar?.updateScale(window.backingScaleFactor)
        avatar?.setDisplayView(self)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window {
            avatar?.updateScale(window.backingScaleFactor)
        }
    }

    private func updateAvatar() {
        if let pin = annotation as? LiveLocationPin {
            avatar?.setPeer(account: pin.account, peer: pin.peer)
        }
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

    private func activate() {
        (annotation as? LiveLocationPin)?.recenter()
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
