import Foundation
import PlatformServices
import WidgetRenderContract

public struct WidgetSurfacePlaceholders {
    private var surfaces: [String: PlatformSurface] = [:]
    private var placed: [String: Bool] = [:]

    public init() {}

    public mutating func surface(_ token: String, make: () -> PlatformSurface?) -> PlatformSurface? {
        if let existing = surfaces[token] { return existing }
        guard surfaces.count < WidgetRenderLimits.maxSurfaces, let made = make() else { return nil }
        surfaces[token] = made
        return made
    }

    public mutating func laidOut(_ token: String, size: CGSize, active: Bool) {
        if !(size.width.isFinite && size.height.isFinite && size.width >= 1 && size.height >= 1) {
            placed[token] = nil
            surfaces[token] = nil
        } else if surfaces[token] != nil {
            placed[token] = active
        }
    }

    public mutating func removeAll() {
        surfaces.removeAll()
        placed.removeAll()
    }

    public func shown(within size: CGSize) -> [WidgetRemoteSurface] {
        let shown = placed.sorted { $0.key < $1.key }.compactMap { token, active -> WidgetRemoteSurface? in
            guard let surface = surfaces[token], surface.parentSurface != nil else { return nil }
            return WidgetRemoteSurface(token: token, rect: surface.frame, active: active)
        }
        return WidgetRemoteSurface.bounded(shown, within: size)
    }
}
