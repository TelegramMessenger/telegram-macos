import AppAnalytics
import InputDataUI
import MapKit
import Postbox
import TelegramContext
import TelegramCore

public protocol LocationChatInteraction: AnyObject {
    var locationContext: (any AccountContextProtocol) { get }
    var locationPeerId: PeerId { get }
    func sendPickedLocation(_ coordinate: CLLocationCoordinate2D, _ venue: MapVenue?)
}

public extension AppAction where Input == (any LocationChatInteraction, AnalyticsContext, () -> Void), Output == Void {
    static var locationConfirmSend: Self { .init("location.confirmSend") }
}

enum LocationAppActions {
    static func confirmSend(_ interaction: any LocationChatInteraction, analyticsContext: AnalyticsContext, invoke: @escaping () -> Void) {
        let context = interaction.locationContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: interaction.locationPeerId, inherited: analyticsContext)
        origin.withPresentation {
            let confirmed = {
                Analytics.shared.captureContext(engine: context.engine, peerId: interaction.locationPeerId, inherited: origin).withPresentation(invoke)
            }
            if AppActions.perform(.locationConfirmSend, context, (interaction, origin, confirmed)) == nil { confirmed() }
        }
    }
}

public enum LocationLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("location.picker", bundle: .module, requiresAccount: true, make: picker)
        LoomScreenRegistry.registerScreen("location.preview", bundle: .module, requiresAccount: true) { _, arguments in
            guard let venue = arguments.state["venue"], let coordinate = CLLocationCoordinate2D(loomValue: venue) else { return nil }
            return LoomScreenConfiguration(media: { element, changed in
                guard element.style.image.hasPrefix("venue-preview:") else { return nil }
                return LocationMapView(pin: coordinate, changed: changed)
            })
        }
        LoomScreenRegistry.registerScreen("location.livepreview", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            let peer = arguments.native("peer", as: (any Peer).self)
            let account = context.account
            return LoomScreenConfiguration(media: { element, changed in
                guard element.style.image.hasPrefix(LiveLocationMap.prefix) else { return nil }
                return LiveLocationMap(account: account, peer: peer, recenter: { changed(.bool(true)) })
            })
        }
    }
}
