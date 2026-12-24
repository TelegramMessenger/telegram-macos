import Foundation

@_spi(WidgetRenderXPC)
public final class WidgetHostedSurfaces<Surface> {
    private var placed: [String: Surface] = [:]
    public var isEmpty: Bool { placed.isEmpty }

    public init() {}

    public func place(_ surfaces: [WidgetRemoteSurface], visible: () -> Bool,
                      make: (String) -> Surface?, remove: (Surface) -> Void,
                      position: (Surface, CGRect) -> Void, layout: (String, CGSize, Bool) -> Void) -> [WidgetRemoteSurface] {
        let wanted = Set(surfaces.map(\.token))
        for (token, surface) in placed where !wanted.contains(token) {
            remove(surface)
            placed[token] = nil
            layout(token, CGSize(), false)
        }
        var shown: [WidgetRemoteSurface] = []
        for surface in surfaces {
            let token = surface.token
            if placed[token] == nil, let target = make(token) { placed[token] = target }
            guard let target = placed[token] else { continue }
            position(target, surface.rect)
            layout(token, surface.rect.size, surface.active && visible())
            shown.append(surface)
        }
        return shown
    }
}

@_spi(WidgetRenderXPC)
public struct WidgetSnapshotLayout {
    public static let maxPixels = 4 << 20
    public let size: CGSize
    public let width: Int
    public let rows: Int
    public let bytesPerRow: Int
    public var byteCount: Int { bytesPerRow * rows }

    public init?<Surface>(_ allocation: RetainedWidgetSurface<Surface>, geometry: WidgetFrameGeometry) {
        size = geometry.shownSize
        guard size.width > 0, size.height > 0, geometry.top == 0, size.height + 1 >= geometry.height,
              let requested = Int(exactly: (size.height * geometry.scale).rounded(.up)) else { return nil }
        rows = min(allocation.height, max(1, requested))
        width = allocation.width
        bytesPerRow = allocation.bytesPerRow
        guard width <= Self.maxPixels / rows, bytesPerRow <= Self.maxPixels * 4 / rows else { return nil }
    }
}

@_spi(WidgetRenderXPC)
public extension WidgetRemoteMenu {
    func presentation(within size: CGSize, flipped: Bool) -> (menu: WidgetRemoteMenu, anchor: CGRect)? {
        guard size.width.isFinite, size.height.isFinite, let menu = bounded(within: size) else { return nil }
        let y = flipped ? menu.top : Double(size.height) - menu.top - menu.height
        return (menu, NSMakeRect(menu.x, y, menu.width, menu.height))
    }
}
