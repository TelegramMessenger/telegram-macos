import LoomCore
import Foundation
import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices

extension PlatformCoordinate {
    var loomValue: Value { .record(["latitude": .double(latitude), "longitude": .double(longitude)]) }
}

final class LocationMapView: LoomSlotView {
    static let prefix = "location-preview:"
    private let map: PlatformPreviewMap, changed: (Value) -> Void, initialPeer: EnginePeer?
    private let author: (EnginePeer.Id) -> Signal<EnginePeer?, NoError>, avatar: (EnginePeer, CGFloat) -> Signal<LoomPixelImage?, NoError>
    private let authorDisposable = MetaDisposable()
    private var resolvedAuthor: (id: EnginePeer.Id, peer: EnginePeer?)?, pin: (coordinate: PlatformCoordinate, peer: EnginePeer?)?
    private var radius: CGFloat = 0, maskSize = CGSize.zero, layout: PlatformObservation?
    private var request: (center: PlatformCoordinate, span: Double, revision: Int)?, pending: LocationMapControl.Focus?, isSettingRegion = false

    init?(peer: EnginePeer? = nil, map: PlatformPreviewMap?,
          author: @escaping (EnginePeer.Id) -> Signal<EnginePeer?, NoError> = { _ in .never() },
          avatar: @escaping (EnginePeer, CGFloat) -> Signal<LoomPixelImage?, NoError> = { _, _ in .never() }, changed: @escaping (Value) -> Void) {
        guard let map, let host = map.host as? LoomHost else { return nil }
        (self.map, initialPeer, self.author, self.avatar, self.changed) = (map, peer, author, avatar, changed)
        super.init(host)
        map.onEvent = { [weak self] in self?.handle($0) }
        layout = map.host.observeLayout { [weak self] in self?.layoutMap() }
    }

    deinit { authorDisposable.dispose() }

    private func handle(_ event: PlatformMapEvent) {
        switch event {
        case let .userLocation(fix): changed(["latitude": .double(fix.latitude), "longitude": .double(fix.longitude)])
        case .locationDenied: changed("denied")
        case .regionWillChange where request != nil && !isSettingRegion && map.movesUnderPointer: changed("pan")
        default: break
        }
    }

    private func layoutMap() {
        let bounds = map.host.bounds
        guard !bounds.isEmpty else { return }
        if maskSize != bounds.size { maskSize = bounds.size; map.roundCorners(radius) }
        guard let pending else { return }
        self.pending = nil
        isSettingRegion = true
        map.focus(pending.coordinate, span: pending.span, animated: pending.animated)
        isSettingRegion = false
    }

    override func updateSlot(_ element: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        let source = element.image
        guard source.hasPrefix(Self.prefix) else { return }
        let parts = source.dropFirst(Self.prefix.count).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, let pin = parts.first?.split(separator: ",", omittingEmptySubsequences: false),
              pin.count == 4, let lat = Double(pin[0]), let lon = Double(pin[1]),
              let coordinate = PlatformCoordinate(latitude: lat, longitude: lon), let revision = Int(pin[3]) else { return }
        var center = coordinate, span = 0.05
        if parts.count == 2 {
            let camera = parts[1].split(separator: ",", omittingEmptySubsequences: false)
            guard camera.count == 3, let lat = Double(camera[0]), let lon = Double(camera[1]),
                  let point = PlatformCoordinate(latitude: lat, longitude: lon),
                  let delta = Double(camera[2]), (0.001...1).contains(delta) else { return }
            center = point
            span = delta
        }
        updatePin(coordinate, Int64(pin[2]).map(EnginePeer.Id.init))
        map.setAccessibilityLabel(element.accessibilityLabel)
        map.setAppearance(isDark: theme.isDark)
        let radius = theme.colors["background"] == theme.colors["card"] ? 0 : element.cornerRadius
        if self.radius != radius { self.radius = radius; map.roundCorners(radius) }
        guard request?.center != center || request?.span != span || request?.revision != revision else { return }
        pending = (center, span, request != nil && (animated || request?.revision != revision))
        request = (center, span, revision)
        layoutMap()
    }

    private func updatePin(_ coordinate: PlatformCoordinate, _ authorId: EnginePeer.Id?) {
        if let authorId, resolvedAuthor?.id != authorId {
            resolvedAuthor = (authorId, nil)
            authorDisposable.set((author(authorId) |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, self.resolvedAuthor?.id == authorId else { return }
                self.resolvedAuthor = (authorId, peer)
                if let current = self.pin?.coordinate { self.applyPin(current, peer ?? self.initialPeer) }
            }))
        } else if authorId == nil {
            resolvedAuthor = nil
            authorDisposable.set(nil)
        }
        let peer = resolvedAuthor?.peer ?? initialPeer
        if pin?.coordinate != coordinate || pin?.peer != peer { applyPin(coordinate, peer) }
    }

    private func applyPin(_ coordinate: PlatformCoordinate, _ peer: EnginePeer?) {
        pin = (coordinate, peer)
        let artwork: PlatformMapPin.Artwork = peer.map { [avatar] peer in
            .avatar { scale, show in PlatformBlockObservation((avatar(peer, scale) |> deliverOnMainQueue).start(next: { show($0.map { PlatformImage($0) }) }).dispose) }
        } ?? .icon(PlatformImage(darkAppearance.icons[.locationMapPin]))
        map.setPin(PlatformMapPin(artwork, accessibilityLabel: L.voiceOver.commonLocation) { [weak self] in self?.changed("pin") }, at: coordinate)
    }
}
