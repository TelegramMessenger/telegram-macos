import Foundation

public struct DesktopMapTile: Hashable {
    public let zoom: Int
    public let x: Int
    public let y: Int

    public init(zoom: Int, x: Int, y: Int) { (self.zoom, self.x, self.y) = (zoom, x, y) }
}

public protocol DesktopMapTileTransport {
    func load256RGBA(_ tile: DesktopMapTile, completion: @escaping ([UInt8]?) -> Void) -> PlatformObservation
}

public struct DesktopMapTiming {
    public typealias After = (_ seconds: Double, _ action: @escaping () -> Void) -> PlatformObservation
    public let now: () -> Double, after: After, deliver: (@escaping () -> Void) -> Void

    public init(now: @escaping () -> Double, after: @escaping After, deliver: @escaping (@escaping () -> Void) -> Void) {
        (self.now, self.after, self.deliver) = (now, after, deliver)
    }

    public static let main = DesktopMapTiming(now: { PlatformClock.now }, after: PlatformTimer.onMain, deliver: { action in DispatchQueue.main.async(execute: action) })
}

public extension Platform {
    typealias MapTiles = (_ style: PlatformMapStyle, _ isDark: Bool) -> DesktopMapTileTransport?
    static var desktopMap: (() -> PlatformPreviewMap?)?
    static var mapTiles: MapTiles = { _, _ in nil }
}

public extension PlatformServicing {
    func makeMapView(accessibilityLabel: String) -> PlatformMapView? {
        let map = Platform.desktopMap?()
        map?.setAccessibilityLabel(accessibilityLabel)
        return map
    }

    func makePreviewMap(showsPitchControl: Bool, showsBuildings: Bool) -> PlatformPreviewMap? {
        let map = Platform.desktopMap?()
        map?.showsUserLocation = true
        return map
    }
}
