import LoomCore
import Foundation
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices

extension PlatformCoordinate {
    var loomValue: Value { .record(["latitude": .double(latitude), "longitude": .double(longitude)]) }
    init?(loomValue: Value) {
        guard case let .record(fields) = loomValue, let latitude = fields["latitude"]?.asDouble,
              let longitude = fields["longitude"]?.asDouble else { return nil }
        self.init(latitude: latitude, longitude: longitude)
    }
}

class LocationMapView: LoomHostedControl {
    let map: PlatformPreviewMap
    private var changed: ((Value) -> Void)?
    private var request = "", layout: PlatformObservation?
    private var pending: (PlatformCoordinate, Double, Bool)?
    convenience init?(venue: Value, map: @autoclosure () -> PlatformPreviewMap? = Platform.current.makePreviewMap(showsPitchControl: false, showsBuildings: true), changed: @escaping (Value) -> Void) {
        guard let coordinate = PlatformCoordinate(loomValue: venue), let map = map() else { return nil }
        self.init(map)
        self.changed = changed
        let icon = PlatformImage(TelegramThemeHooks.shared.darkAppearance().icons[.locationMapPin])
        map.setPin(PlatformMapPin(.icon(icon), accessibilityLabel: L.voiceOver.commonLocation) { [weak self] in self?.changed?("pin") }, at: coordinate)
    }

    init?(_ map: PlatformPreviewMap) {
        guard let host = map.host as? LoomHost else { return nil }
        self.map = map
        super.init(host)
        map.onEvent = { [weak self] in self?.handle($0) }
        layout = map.host.observeLayout { [weak self] in
            guard let self, !self.map.host.bounds.isEmpty else { return }
            self.layoutMap()
        }
    }

    func handle(_ event: PlatformMapEvent) {
        guard case let .userLocation(fix) = event else { return }
        changed?(.record(["latitude": .double(fix.latitude), "longitude": .double(fix.longitude)]))
    }
    func layoutMap() {
        guard let (center, delta, animated) = pending, !map.host.bounds.isEmpty else { return }
        pending = nil
        map.focus(center, span: delta, animated: animated)
    }
    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        map.setAppearance(isDark: theme.isDark)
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
    private var radius: CGFloat = 0, maskSize = CGSize.zero
    private let initialPeer: Peer?, recenter: () -> Void
    private let author: (PeerId) -> Signal<Peer?, NoError>, avatar: (Peer, CGFloat) -> Signal<LoomPixelImage?, NoError>
    private var resolvedAuthor: (id: PeerId, peer: Peer?)?, pin: (coordinate: PlatformCoordinate, peer: Peer?)?
    private let authorDisposable = MetaDisposable()
    private var recenterRequest = 0, followsPin = true, isSettingRegion = false, hasFocused = false

    init?(peer: Peer?, map: PlatformPreviewMap? = Platform.current.makePreviewMap(showsPitchControl: true, showsBuildings: true), author: @escaping (PeerId) -> Signal<Peer?, NoError>,
          avatar: @escaping (Peer, CGFloat) -> Signal<LoomPixelImage?, NoError>, recenter: @escaping () -> Void) {
        guard let map else { return nil }
        (self.initialPeer, self.author, self.avatar, self.recenter) = (peer, author, avatar, recenter)
        super.init(map)
    }

    deinit { authorDisposable.dispose() }

    override func handle(_ event: PlatformMapEvent) {
        if event == .regionWillChange, hasFocused, !isSettingRegion, map.movesUnderPointer { followsPin = false }
    }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let parts = element.style.image.dropFirst(Self.prefix.count).split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 4, let latitude = Double(parts[0]), let longitude = Double(parts[1]), let request = Int(parts[3]),
              let coordinate = PlatformCoordinate(latitude: latitude, longitude: longitude) else { return }
        map.setAccessibilityLabel(element.style.accessibilityLabel)
        super.update(element, theme: theme, animated: animated)
        let radius = theme.colors["background"] == theme.colors["card"] ? 0 : element.style.cornerRadius
        if self.radius != radius { self.radius = radius; map.roundCorners(radius) }
        let authorId = Int64(parts[2]).map(PeerId.init)
        if let authorId, resolvedAuthor?.id != authorId {
            resolvedAuthor = (authorId, nil)
            authorDisposable.set((author(authorId) |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, self.resolvedAuthor?.id == authorId else { return }
                self.resolvedAuthor = (authorId, peer)
                if let current = self.pin?.coordinate { self.applyPin(coordinate: current, peer: peer ?? self.initialPeer) }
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

    private func applyPin(coordinate: PlatformCoordinate, peer: Peer?) {
        pin = (coordinate, peer)
        let load = peer.map { [avatar] peer -> PlatformMapPin.AvatarLoader in
            { scale, show in PlatformBlockObservation((avatar(peer, scale) |> deliverOnMainQueue).start(next: { show($0.map { PlatformImage($0) }) }).dispose) }
        }
        map.setPin(PlatformMapPin(.avatar(load), accessibilityLabel: L.voiceOver.commonLocation, press: recenter), at: coordinate)
    }

    override func layoutMap() {
        let size = map.host.bounds.size
        if maskSize != size { maskSize = size; map.roundCorners(radius) }
        if !hasFocused { focusPin(animated: false) }
    }

    private func focusPin(animated: Bool) {
        guard let pin, !map.host.bounds.isEmpty else { return }
        isSettingRegion = true
        map.focus(pin.coordinate, span: 0.05, animated: animated)
        isSettingRegion = false
        hasFocused = true
    }
}
