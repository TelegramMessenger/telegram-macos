import Cocoa
import Postbox
import SwiftSignalKit
import TelegramCore
import ChatHistoryModel
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext

public func PeerMediaPhotosController(context: any AccountContextProtocol, chatInteraction: AnyObject, threadInfo: ThreadInfo?, peerId: PeerId, tags: MessageTags, isEmbeddedInProfile: Bool = false, page: PeerMediaPhotosPage, profileTheme: Signal<PeerMediaProfileColors?, NoError> = .single(nil)) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let interaction: any PeerMediaChatInteraction
    if let adapted = chatInteraction as? any PeerMediaChatInteraction {
        interaction = adapted
    } else if PeerMediaUIHooks.isInstalled {
        interaction = PeerMediaUIHooks.shared.adaptChatInteraction(chatInteraction, context, peerId)
    } else {
        interaction = PlaceholderPeerMediaChatInteraction(context: context, peerId: peerId)
    }
    let feature = PeerMediaPhotosLoomLibrary.make(context: context, chatInteraction: interaction, threadInfo: threadInfo, peerId: peerId, tags: tags, isEmbeddedInProfile: isEmbeddedInProfile, page: page, profileTheme: profileTheme)
    let screen = LoomScreens.make(.bundled(id: "peermedia.photos", bundle: .module), environment: environment, account: context, title: " ", libraries: feature.libraries, media: feature.media, images: feature.images, meta: feature.meta) as? LoomScreenController
    screen?.isEmbeddedPage = true
    screen?.pageElasticity = .none
    return screen
}
