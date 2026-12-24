import Foundation

public enum PlatformMapStyle: String { case standard = "map", satellite, hybrid }

public enum PlatformMapEvent: Equatable { case userLocation(PlatformLocationFix), regionWillChange, regionDidChange, locationDenied }

public protocol PlatformMapView: AnyObject {
    var host: PlatformHost { get }
    var style: PlatformMapStyle { get set }
    var showsUserLocation: Bool { get set }
    var onEvent: ((PlatformMapEvent) -> Void)? { get set }
    func focus(_ coordinate: PlatformCoordinate?, span: Double, animated: Bool)
    func zoom(by factor: Double)
    func coordinate(at point: CGPoint) -> PlatformCoordinate?
}

public struct PlatformMapPin {
    public typealias AvatarLoader = (_ scale: CGFloat, _ show: @escaping (PlatformImage?) -> Void) -> PlatformObservation
    public enum Artwork { case icon(PlatformImage), avatar(AvatarLoader?) }
    public let artwork: Artwork, accessibilityLabel: String?, press: (() -> Void)?

    public init(_ artwork: Artwork, accessibilityLabel: String? = nil, press: (() -> Void)? = nil) {
        (self.artwork, self.accessibilityLabel, self.press) = (artwork, accessibilityLabel, press)
    }
}

public protocol PlatformPreviewMap: PlatformMapView {
    var movesUnderPointer: Bool { get }
    func setAccessibilityLabel(_ label: String)
    func setAppearance(isDark: Bool)
    func roundCorners(_ radius: CGFloat)
    func setPin(_ pin: PlatformMapPin, at coordinate: PlatformCoordinate)
}
