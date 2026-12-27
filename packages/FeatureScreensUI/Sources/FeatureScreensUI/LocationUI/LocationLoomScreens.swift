import AppAnalytics; import ChatModeTypes
import Foundation
import InputDataUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum LocationAppActions {
    static func confirmSend(_ interaction: any LocationChatInteraction, analyticsContext: AnalyticsContext, invoke: @escaping () -> Void) {
        let context = interaction.interactionContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: interaction.peerId, inherited: analyticsContext)
        origin.withPresentation {
            let confirmed = {
                Analytics.shared.captureContext(engine: context.engine, peerId: interaction.peerId, inherited: origin).withPresentation(invoke)
            }
            interaction.confirmLocationSend(analyticsContext: origin, confirmed)
        }
    }
}

final class LocationPreviewPage: LoomBoundLibrary {
    private let context: any AccountContextProtocol, peer: (any Peer)?
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, peer) = (context, arguments.native("peer"))
    }
    func bind(_ screen: inout LoomScreenConfiguration) {
        guard screen.media == nil else { return }
        screen.media = { [context, peer] element, changed in
            guard element.style.image.hasPrefix(LocationMapView.prefix) else { return nil }
            let mapView = Platform.current.makePreviewMap(showsPitchControl: peer != nil, showsBuildings: true)
            return LocationMapView(peer: peer, map: mapView, author: { id in
                context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> map { $0?._asPeer() }
            }, avatar: { peer, scale in
                let photo = PeerPhoto.peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil)
                return peerAvatarImage(account: context.account, photo: photo, displayDimensions: CGSize(width: 40, height: 40), scale: scale, font: .avatar(14)) |> map { $0.0 }
            }, changed: changed)
        }
    }
}
