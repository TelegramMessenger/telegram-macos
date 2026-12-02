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
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let confirmed = {
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: interaction.locationPeerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            invoke()
        }
        if AppActions.perform(.locationConfirmSend, context, (interaction, origin, confirmed)) == nil {
            confirmed()
        }
    }
}

public enum LocationLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("location.livepreview", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            let peer = arguments.native("peer", as: (any Peer).self)
            let screen = LocationLoomLibrary.make(context: context, peer: peer)
            return LoomScreenConfiguration(libraries: screen.libraries, media: screen.media)
        }
    }
}
