import Foundation
import TelegramRust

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
            remove(surface); placed[token] = nil; layout(token, CGSize(), false)
        }
        return surfaces.compactMap { surface in
            let token = surface.token
            if placed[token] == nil, let target = make(token) { placed[token] = target }
            guard let target = placed[token] else { return nil }
            position(target, surface.rect)
            layout(token, surface.rect.size, surface.active && visible())
            return surface
        }
    }
}

@_spi(WidgetRenderXPC)
public struct WidgetSnapshotLayout {
    public static let maxPixels = 4 << 20
    public let size: CGSize
    public let width: Int, rows: Int, bytesPerRow: Int
    public var byteCount: Int { bytesPerRow * rows }

    public init?(_ allocation: WidgetSurfaceAllocation, geometry: WidgetFrameGeometry) {
        let w = WidgetRustRule.words([
            WidgetRustRule.u(allocation.width), WidgetRustRule.u(allocation.height), WidgetRustRule.u(allocation.bytesPerRow),
            Double(geometry.shownSize.width).bitPattern, Double(geometry.shownSize.height).bitPattern,
            Double(geometry.top).bitPattern, Double(geometry.height).bitPattern, Double(geometry.scale).bitPattern,
        ])
        guard let out = WidgetRustRule.call(.snapshotRows, w, 8) else { return nil }
        var r = TelegramRustReader(out)
        guard let rows = r.i64(), r.offset == out.count else { return nil }
        size = geometry.shownSize; width = allocation.width; self.rows = rows; bytesPerRow = allocation.bytesPerRow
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
