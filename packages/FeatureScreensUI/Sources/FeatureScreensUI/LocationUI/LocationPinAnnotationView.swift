import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils

extension PlatformCoordinate {
    var loomValue: Value { .record(["latitude": .double(latitude), "longitude": .double(longitude)]) }
    init?(loomValue: Value) {
        guard case let .record(fields) = loomValue, let latitude = fields["latitude"]?.asDouble,
              let longitude = fields["longitude"]?.asDouble else { return nil }
        self.init(latitude: latitude, longitude: longitude)
    }
}

class LocationMapView: LoomHostedControl {
    let map: PlatformMapView
    private var changed: ((Value) -> Void)?
    private var request = ""
    private var pending: (PlatformCoordinate, Double, Bool)?
    private var layout: PlatformObservation?

    convenience init?(venue: Value, map: PlatformMapView? = nil, changed: @escaping (Value) -> Void) {
        guard let pin = PlatformCoordinate(loomValue: venue) else { return nil }
        self.init(map: map)
        self.changed = changed
        self.map.setPin(coordinate: pin, style: .standard(image: TelegramThemeHooks.shared.darkAppearance().icons[.locationMapPin], accessibilityLabel: L.voiceOver.commonLocation))
    }

    init?(map: PlatformMapView? = nil) {
        guard let map = map ?? Platform.current.makeMapView(accessibilityLabel: ""), let host = map.host as? LoomHost else { return nil }
        self.map = map
        super.init(host)
        map.showsZoomControls = true
        map.showsUserLocation = true
        map.showsBuildings = true
        map.onEvent = { [weak self] in self?.handle($0) }
        layout = map.host.observeLayout { [weak self] in
            guard let self, !self.map.host.bounds.isEmpty else { return }
            self.layoutMap()
        }
    }

    deinit {
        layout?.cancel()
        map.onEvent = nil
    }

    func handle(_ event: PlatformMapEvent) {
        switch event {
        case .pinActivated:
            changed?("pin")
        case let .userLocation(fix):
            if let coordinate = PlatformCoordinate(latitude: fix.latitude, longitude: fix.longitude) {
                changed?(coordinate.loomValue)
            }
        case .regionWillChange, .regionDidChange, .locationDenied, .userDragged:
            break
        }
    }

    func layoutMap() {
        guard let (center, delta, animated) = pending, !map.host.bounds.isEmpty else { return }
        pending = nil
        map.focus(center, span: delta, animated: animated)
    }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        map.isDark = theme.isDark
        let key = element.style.image
        guard changed != nil, request != key else { return }
        let parts = key.dropFirst("venue-preview:".count).split(separator: ",")
        guard parts.count == 4, let lat = Double(parts[0]), let lon = Double(parts[1]),
              let delta = Double(parts[2]), (0.001...1).contains(delta),
              let center = PlatformCoordinate(latitude: lat, longitude: lon) else { return }
        pending = (center, delta, animated && !request.isEmpty)
        request = key
        layoutMap()
    }
}

final class LiveLocationMap: LocationMapView {
    static let prefix = "location-preview:"
    private let account: Account, initialPeer: Peer?, recenter: () -> Void
    private var resolvedAuthor: (id: PeerId, peer: Peer?)?
    private var pinCoordinate: PlatformCoordinate?
    private var pinPeer: Peer?
    private var avatarImage: AnyObject?
    private let authorDisposable = MetaDisposable()
    private let avatarDisposable = MetaDisposable()
    private var recenterRequest = 0, followsPin = true, hasFocused = false

    init?(account: Account, peer: Peer?, map: PlatformMapView? = nil, recenter: @escaping () -> Void) {
        (self.account, self.initialPeer, self.recenter) = (account, peer, recenter)
        super.init(map: map)
        self.map.showsPitchControl = true
    }

    deinit {
        authorDisposable.dispose()
        avatarDisposable.dispose()
    }

    override func handle(_ event: PlatformMapEvent) {
        switch event {
        case .pinActivated:
            recenter()
        case .userDragged:
            if hasFocused { followsPin = false }
        default:
            super.handle(event)
        }
    }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let parts = element.style.image.dropFirst(Self.prefix.count).split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 4, let latitude = Double(parts[0]), let longitude = Double(parts[1]), let request = Int(parts[3]),
              let coordinate = PlatformCoordinate(latitude: latitude, longitude: longitude) else { return }
        map.accessibilityLabel = element.style.accessibilityLabel
        super.update(element, theme: theme, animated: animated)
        let radius = theme.colors["background"] == theme.colors["card"] ? 0 : element.style.cornerRadius
        if map.cornerRadius != radius { map.cornerRadius = radius }
        let authorId = Int64(parts[2]).map(PeerId.init)
        if let authorId, resolvedAuthor?.id != authorId {
            resolvedAuthor = (authorId, nil)
            authorDisposable.set((TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: authorId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, self.resolvedAuthor?.id == authorId else { return }
                self.resolvedAuthor = (authorId, peer?._asPeer())
                if let current = self.pinCoordinate { self.applyPin(coordinate: current, peer: peer?._asPeer() ?? self.initialPeer) }
            }))
        } else if authorId == nil {
            resolvedAuthor = nil
            authorDisposable.set(nil)
        }
        let peer = resolvedAuthor?.peer ?? initialPeer, moved = pinCoordinate != coordinate
        if moved || !arePeersEqual(pinPeer, peer) { applyPin(coordinate: coordinate, peer: peer) }
        if recenterRequest != request {
            recenterRequest = request
            followsPin = true
            focusPin(animated: true)
        } else if moved && followsPin { focusPin(animated: animated && hasFocused) }
    }

    private func applyPin(coordinate: PlatformCoordinate, peer: Peer?) {
        let peerChanged = !arePeersEqual(pinPeer, peer)
        pinCoordinate = coordinate
        pinPeer = peer
        if peerChanged {
            avatarImage = nil
            if let peer {
                let scale = Platform.current.screens.main?.backingScaleFactor ?? 2
                let photo = PeerPhoto.peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil)
                avatarDisposable.set((peerAvatarImage(account: account, photo: photo, displayDimensions: CGSize(width: 40, height: 40), scale: scale, font: .avatar(14)) |> deliverOnMainQueue).start(next: { [weak self] image, _ in
                    guard let self, let current = self.pinCoordinate else { return }
                    self.avatarImage = image
                    self.map.setPin(coordinate: current, style: .liveAvatar(image: image, accessibilityLabel: L.voiceOver.commonLocation))
                }))
            } else {
                avatarDisposable.set(nil)
            }
        }
        map.setPin(coordinate: coordinate, style: .liveAvatar(image: avatarImage, accessibilityLabel: L.voiceOver.commonLocation))
    }

    override func layoutMap() {
        if !hasFocused { focusPin(animated: false) }
    }

    private func focusPin(animated: Bool) {
        guard let pinCoordinate, !map.host.bounds.isEmpty else { return }
        map.focus(pinCoordinate, span: 0.05, animated: animated)
        hasFocused = true
    }
}
