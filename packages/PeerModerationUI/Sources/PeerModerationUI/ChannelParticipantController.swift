import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI
import AppAnalytics

public func ChannelParticipantController(context: any AccountContextProtocol, peerId: PeerId, participant: RenderedChannelParticipant, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let setup = ChannelParticipantLoomLibrary.make(context: context, peerId: peerId, participant: participant, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "channel.participant", bundle: .module), environment: environment, account: context, state: setup.state, libraries: setup.libraries, media: setup.media, mediaMeasure: setup.measure) as? ModalViewController
}
