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
