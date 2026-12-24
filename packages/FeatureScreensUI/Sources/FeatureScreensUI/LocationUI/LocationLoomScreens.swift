import AppAnalytics
import Foundation
import InputDataUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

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
            guard element.style.image.hasPrefix(LiveLocationMap.prefix) else { return nil }
            return LiveLocationMap(peer: peer, author: { id in
                TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> map { $0?._asPeer() }
            }, avatar: { peer, scale in
                let photo = PeerPhoto.peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil)
                return peerAvatarImage(account: account, photo: photo, displayDimensions: CGSize(width: 40, height: 40), scale: scale, font: .avatar(14)) |> map { $0.0 }
            }, recenter: { changed(.bool(true)) })
        }
    }
}
