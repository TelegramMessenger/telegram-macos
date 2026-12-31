import PlatformServices

public protocol PortalParentWindow: AnyObject {
    var portalIdentifier: String { get }
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation
}
