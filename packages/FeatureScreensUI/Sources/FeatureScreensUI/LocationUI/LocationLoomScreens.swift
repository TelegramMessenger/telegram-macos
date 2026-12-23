import AppAnalytics
import InputDataUI
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore

public protocol LocationChatInteraction: AnyObject {
    var locationContext: (any AccountContextProtocol) { get }
    var locationPeerId: PeerId { get }
    func sendPickedLocation(_ coordinate: PlatformCoordinate, _ venue: MapVenue?)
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

final class LiveLocationPage: LoomBoundLibrary {
    private let account: Account, peer: (any Peer)?
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (account, peer) = (context.account, arguments.native("peer"))
    }
    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.media = { [account, peer] element, changed in
            element.style.image.hasPrefix(LiveLocationMap.prefix) ? LiveLocationMap(account: account, peer: peer, recenter: { changed(.bool(true)) }) : nil
        }
    }
}
