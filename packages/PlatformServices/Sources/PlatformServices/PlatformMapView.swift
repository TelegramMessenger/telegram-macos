import Foundation

public enum PlatformMapStyle: String { case standard = "map", satellite, hybrid }

public enum PlatformMapPin {
    case standard(image: AnyObject?, accessibilityLabel: String?)
    case liveAvatar(image: AnyObject?, accessibilityLabel: String?)
}

public enum PlatformMapEvent: Equatable {
    case userLocation(PlatformLocationFix), regionWillChange, regionDidChange, locationDenied, pinActivated, userDragged
}

public protocol PlatformMapView: AnyObject {
    var host: PlatformHost { get }
    var style: PlatformMapStyle { get set }
    var showsUserLocation: Bool { get set }
    var showsZoomControls: Bool { get set }
    var showsBuildings: Bool { get set }
    var showsPitchControl: Bool { get set }
    var isDark: Bool { get set }
    var cornerRadius: CGFloat { get set }
    var accessibilityLabel: String { get set }
    var onEvent: ((PlatformMapEvent) -> Void)? { get set }
    func focus(_ coordinate: PlatformCoordinate?, span: Double, animated: Bool)
    func zoom(by factor: Double)
    func coordinate(at point: CGPoint) -> PlatformCoordinate?
    func setPin(coordinate: PlatformCoordinate?, style: PlatformMapPin)
}

public extension PlatformMapView {
    var showsZoomControls: Bool { get { false } set {} }
    var showsBuildings: Bool { get { false } set {} }
    var showsPitchControl: Bool { get { false } set {} }
    var isDark: Bool { get { false } set {} }
    var cornerRadius: CGFloat { get { 0 } set {} }
    var accessibilityLabel: String { get { "" } set {} }
    func setPin(coordinate: PlatformCoordinate?, style: PlatformMapPin) {}
}
